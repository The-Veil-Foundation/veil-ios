import Foundation
import Observation
import NetworkExtension
import UserNotifications
#if canImport(WidgetKit)
import WidgetKit
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Drives the Veil Core VPN tunnel from the app side, tracks live speed &
/// 7-day traffic history, handles Pause/Resume, Auto-Failover, VPN On-Demand,
/// and syncs snapshots to Widgets / Live Activities.
@MainActor
@Observable
final class TunnelController {

    private(set) var state: ConnectionState = .disconnected
    private(set) var isPaused: Bool = false
    private(set) var activeServerID: UUID?
    private(set) var activeServerName: String = ""
    private(set) var coreVersion: String = VeilCoreBridge.version()
    private(set) var uplinkBytes: Int64 = 0
    private(set) var downlinkBytes: Int64 = 0
    private(set) var uploadSpeedBps: Double = 0
    private(set) var downloadSpeedBps: Double = 0
    private(set) var coreStats: CoreStatsSnapshot = CoreStatsSnapshot()
    private(set) var logs: String = ""
    private(set) var connectedSince: Date?
    private(set) var isInstalled: Bool = false

    let trafficStore = TrafficStatsStore(fileURL: AppGroup.trafficStatsURL)

    var notifyOnConnect: Bool = false
    var wantsLog: Bool = false

    private weak var boundStore: ServerStore?
    private var manager: NETunnelProviderManager?
    private let statusObserver = ObserverToken()
    private var pollTask: Task<Void, Never>?
    private var pendingServerID: UUID?
    private var applied: AppliedKey?

    // Monotonic speed & daily traffic delta tracking
    private var lastSampleUp: Int64 = 0
    private var lastSampleDown: Int64 = 0
    private var lastSampleTime: TimeInterval = 0
    private var lastFailoverAt: Date = .distantPast
    private var failoverInFlight = false

    var isConnected: Bool { state == .connected }

    init() {
        Task { await loadManager() }
    }

    deinit {
        statusObserver.clear()
    }

    func bind(store: ServerStore) {
        boundStore = store
    }

    // MARK: - Profile & On-Demand

    func loadManager() async {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        let existing = managers.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }
        manager = existing
        isInstalled = existing != nil
        if let existing {
            observe(existing)
            syncState(from: existing.connection.status)
        }
    }

    private func prepareManager(serverName: String,
                                address: String,
                                settings: AppSettings) async throws -> NETunnelProviderManager {
        let target = manager ?? NETunnelProviderManager()

        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = AppGroup.tunnelBundleIdentifier
        proto.serverAddress = address
        proto.providerConfiguration = ["server": serverName]
        proto.disconnectOnSleep = false
        proto.includeAllNetworks = settings.includeAllNetworks

        target.protocolConfiguration = proto
        target.localizedDescription = "Veil"
        target.isEnabled = true

        if settings.onDemandEnabled {
            let connectRule = NEOnDemandRuleConnect()
            switch settings.onDemandMode {
            case .always:
                connectRule.interfaceTypeMatch = .any
            case .wifiOnly:
                connectRule.interfaceTypeMatch = .wiFi
            case .cellularOnly:
                connectRule.interfaceTypeMatch = .cellular
            }
            target.onDemandRules = [connectRule]
            target.isOnDemandEnabled = true
        } else {
            target.onDemandRules = []
            target.isOnDemandEnabled = false
        }

        try await target.saveToPreferences()
        try await target.loadFromPreferences()

        manager = target
        isInstalled = true
        observe(target)
        return target
    }

    private func observe(_ manager: NETunnelProviderManager) {
        statusObserver.clear()
        statusObserver.value = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: manager.connection,
            queue: .main
        ) { [weak self] notification in
            guard let connection = notification.object as? NEVPNConnection else { return }
            let status = connection.status
            Task { @MainActor in self?.syncState(from: status) }
        }
    }

    // MARK: - Connect / Reload / Pause / Disconnect

    func connect(to id: UUID, store: ServerStore) async {
        boundStore = store

        // Pre-flight validation using shared ConfigValidator (mirrors veil-macos).
        if let server = store.resolvedActiveServer(for: id) {
            if let missing = ConfigValidator.missingCredential(server) {
                AppEventLog.shared.recordApp("Validation failed for \(server.name): \(missing)")
                fail(missing)
                return
            }
            if server.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(1...65535).contains(server.port) {
                let msg = "This node needs an address and a port between 1 and 65535."
                AppEventLog.shared.recordApp("Validation failed for \(server.name): \(msg)")
                fail(msg)
                return
            }
        }

        let configJSON: String
        do {
            configJSON = try store.mobileProfileJSON(activeID: id)
        } catch {
            fail(error.localizedDescription)
            return
        }
        let session = store.tunnelSession(for: id)
        do {
            try TunnelConfigWriter.write(configJSON: configJSON, session: session)
        } catch {
            fail(error.localizedDescription)
            return
        }

        pendingServerID = id
        activeServerName = session.serverName
        applied = AppliedKey(store: store, activeID: id)

        if state == .connected, let providerSession = manager?.connection as? NETunnelProviderSession {
            AppEventLog.shared.recordApp("Hot-reloading tunnel to \(session.serverName)")
            do {
                try providerSession.sendProviderMessage(TunnelRequest(.reload).encoded()) { [weak self] data in
                    Task { @MainActor in
                        self?.activeServerID = id
                        self?.isPaused = false
                        if let data, let status = TunnelStatus.decode(data) {
                            self?.apply(status)
                        }
                        self?.publishWidgetSnapshot()
                    }
                }
                return
            } catch {
                // Fall through to full start
            }
        }

        state = .connecting
        isPaused = false
        AppEventLog.shared.recordApp("Connecting to \(session.serverName)")
        do {
            let target = try await prepareManager(serverName: session.serverName,
                                                  address: session.serverAddress,
                                                  settings: store.settings)
            try target.connection.startVPNTunnel()
        } catch {
            fail(Self.describe(error))
        }
    }

    func applyChanges(store: ServerStore) async {
        guard isConnected, let id = activeServerID ?? pendingServerID else { return }
        await connect(to: id, store: store)
    }

    func hasUnappliedChanges(store: ServerStore) -> Bool {
        guard isConnected, let applied, let id = activeServerID ?? pendingServerID else {
            return false
        }
        return AppliedKey(store: store, activeID: id) != applied
    }

    func togglePause() async {
        guard isConnected, let session = manager?.connection as? NETunnelProviderSession else { return }
        let cmd: TunnelCommand = isPaused ? .resume : .pause
        AppEventLog.shared.recordApp(isPaused ? "Resuming tunnel" : "Pausing tunnel")
        let response: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(TunnelRequest(cmd).encoded()) { data in
                    continuation.resume(returning: data)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        if let response, let status = TunnelStatus.decode(response) {
            apply(status)
        } else {
            isPaused.toggle()
        }
        publishWidgetSnapshot()
    }

    func setQuiet(_ quiet: Bool) {
        guard isConnected, let session = manager?.connection as? NETunnelProviderSession else { return }
        try? session.sendProviderMessage(TunnelRequest(.setQuiet, quiet: quiet).encoded(), responseHandler: nil)
    }

    func resolveHost(_ host: String) async -> String? {
        guard isConnected, let session = manager?.connection as? NETunnelProviderSession else { return nil }
        let response: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(TunnelRequest(.resolveHost, host: host).encoded()) { data in
                    continuation.resume(returning: data)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        return response.flatMap { TunnelStatus.decode($0)?.resolvedIP }
    }

    func disconnect() {
        AppEventLog.shared.recordApp("Disconnecting tunnel")
        manager?.connection.stopVPNTunnel()
        pendingServerID = nil
        isPaused = false
        publishWidgetSnapshot()
    }

    func removeProfile() async {
        guard let manager else { return }
        try? await manager.removeFromPreferences()
        self.manager = nil
        isInstalled = false
        state = .disconnected
        isPaused = false
        publishWidgetSnapshot()
    }

    // MARK: - Offline / Live Node Validation via VeilCoreBridge

    enum CheckOutcome: Equatable {
        case ok
        case failed(String)
        case unavailable
    }

    func check(_ server: ProxyConfig, store: ServerStore? = nil) async -> CheckOutcome {
        if let missing = ConfigValidator.missingCredential(server) { return .failed(missing) }
        guard VeilCoreProfileBuilder.supports(server) else {
            return .failed("Unsupported protocol: \(server.proto.rawValue)")
        }
        let settings = store?.settings ?? AppSettings()
        let allServers = store?.allServers ?? [server]
        let json: String
        do {
            json = try VeilCoreProfileBuilder.mobileProfileJSON(active: server, allServers: allServers, settings: settings)
        } catch {
            return .failed(error.localizedDescription)
        }
        let geoPath = AppGroup.geoDirectory.path
        let errorMsg = await Task.detached(priority: .userInitiated) {
            VeilCoreBridge.validate(config: json, geoDir: geoPath)
        }.value
        if let errorMsg { return .failed(errorMsg) }
        return .ok
    }

    // MARK: - State

    private func syncState(from status: NEVPNStatus) {
        switch status {
        case .connected:
            let wasConnected = (state == .connected)
            activeServerID = pendingServerID ?? activeServerID ?? Self.lastActiveID
            state = .connected
            if connectedSince == nil { connectedSince = Date() }
            resetSpeedTracking()
            startPolling()
            if notifyOnConnect && !wasConnected {
                NotificationManager.notify(title: "Connected", body: activeServerName)
            }
        case .connecting, .reasserting, .disconnecting:
            state = .connecting
        case .disconnected, .invalid:
            let wasActive = (state == .connected || state == .connecting)
            stopPolling()
            connectedSince = nil
            activeServerID = nil
            applied = nil
            isPaused = false
            uploadSpeedBps = 0
            downloadSpeedBps = 0
            if let reason = readLastError(), wasActive {
                state = .failed(reason)
            } else {
                state = .disconnected
                if notifyOnConnect && wasActive {
                    NotificationManager.notify(title: "Disconnected", body: activeServerName)
                }
            }
        @unknown default:
            state = .disconnected
        }
        publishWidgetSnapshot()
    }

    static var lastActiveID: UUID?

    private func fail(_ message: String) {
        AppEventLog.shared.recordApp("Tunnel error: \(message)", level: .error)
        state = .failed(message)
        publishWidgetSnapshot()
    }

    private func readLastError() -> String? {
        guard let data = try? Data(contentsOf: AppGroup.lastErrorURL),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        try? FileManager.default.removeItem(at: AppGroup.lastErrorURL)
        return text
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        guard nsError.domain == NEVPNErrorDomain,
              let code = NEVPNError.Code(rawValue: nsError.code) else {
            return error.localizedDescription
        }
        switch code {
        case .configurationInvalid:
            return "The VPN configuration was rejected by the system."
        case .configurationDisabled:
            return "The VPN configuration is turned off in Settings."
        case .connectionFailed:
            return "The tunnel could not start. Check the log for details."
        case .configurationStale:
            return "The VPN configuration changed — try again."
        case .configurationReadWriteFailed:
            return "Could not talk to the VPN service. NetworkExtension does not run in the Simulator — use a real device."
        case .configurationUnknown:
            return "No VPN configuration is installed yet."
        @unknown default:
            return error.localizedDescription
        }
    }

    // MARK: - Live status & Auto-Failover

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshStatus()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refreshStatus() async {
        guard let session = manager?.connection as? NETunnelProviderSession,
              session.status == .connected else { return }
        let request = TunnelRequest(.status, includeLog: wantsLog)
        let response: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(request.encoded()) { data in
                    continuation.resume(returning: data)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        guard let response, let status = TunnelStatus.decode(response) else { return }
        apply(status)
    }

    func clearLogs() {
        logs = ""
        guard let session = manager?.connection as? NETunnelProviderSession else { return }
        try? session.sendProviderMessage(TunnelRequest(.clearLog).encoded(), responseHandler: nil)
    }

    private func resetSpeedTracking() {
        lastSampleUp = 0
        lastSampleDown = 0
        lastSampleTime = ProcessInfo.processInfo.systemUptime
    }

    private func apply(_ status: TunnelStatus) {
        if !status.coreVersion.isEmpty { coreVersion = status.coreVersion }
        isPaused = status.paused
        coreStats = status.stats

        let now = ProcessInfo.processInfo.systemUptime
        if lastSampleTime > 0, now > lastSampleTime {
            let dt = now - lastSampleTime
            let upDelta = max(0, status.uplinkBytes - lastSampleUp)
            let downDelta = max(0, status.downlinkBytes - lastSampleDown)
            uploadSpeedBps = Double(upDelta) / dt
            downloadSpeedBps = Double(downDelta) / dt
            if upDelta > 0 || downDelta > 0 {
                trafficStore.record(downDelta: downDelta, upDelta: upDelta)
            }
        }
        lastSampleUp = status.uplinkBytes
        lastSampleDown = status.downlinkBytes
        lastSampleTime = now

        uplinkBytes = status.uplinkBytes
        downlinkBytes = status.downlinkBytes
        if wantsLog, logs != status.log { logs = status.log }
        if !status.serverName.isEmpty { activeServerName = status.serverName }
        if let startedAt = status.startedAt, connectedSince == nil {
            connectedSince = startedAt
        }
        if status.failoverRequested {
            triggerAutoFailoverIfAllowed()
        }
    }

    private func triggerAutoFailoverIfAllowed() {
        guard !failoverInFlight,
              Date().timeIntervalSince(lastFailoverAt) >= 6.0,
              let store = boundStore,
              store.settings.autoFailoverEnabled,
              let failedID = activeServerID else { return }

        failoverInFlight = true
        lastFailoverAt = Date()
        Task {
            defer { failoverInFlight = false }
            let activeSubID = store.subscriptionContaining(serverID: failedID)?.id
            let candidates = SmartPick.failoverCandidates(
                excluding: failedID,
                servers: store.allServers,
                annotations: store.settings.nodeAnnotations,
                pings: [:],
                activeSubscriptionID: activeSubID,
                subscriptionForServer: { store.subscriptionContaining(serverID: $0)?.id }
            )
            guard let next = candidates.first else { return }
            AppEventLog.shared.recordApp("Auto-failover switching to \(next.name)", level: .warn)
            store.selectedServerID = next.id
            store.save()
            await connect(to: next.id, store: store)
        }
    }

    // MARK: - Widget Snapshot Sync

    func publishWidgetSnapshot() {
        let favorites: [WidgetFavorite] = (boundStore?.allServers ?? [])
            .filter { boundStore?.settings.nodeAnnotations[$0.id]?.pinned == true }
            .prefix(8)
            .map { server in
                let override = boundStore?.settings.nodeAnnotations[server.id]?.nameOverride
                let title = (override?.isEmpty == false ? override! : server.name)
                return WidgetFavorite(id: server.id, name: title)
            }

        let fallbackName = boundStore?.server(withID: boundStore?.selectedServerID)?.name ?? "Veil"
        let snap = WidgetSnapshot(
            isConnected: state == .connected && !isPaused,
            isConnecting: state == .connecting,
            isPaused: isPaused,
            serverID: activeServerID ?? boundStore?.selectedServerID,
            serverName: activeServerName.isEmpty ? fallbackName : activeServerName,
            connectedSince: connectedSince,
            downlinkBytes: downlinkBytes,
            uplinkBytes: uplinkBytes,
            favorites: favorites,
            updatedAt: Date()
        )
        snap.save()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        syncLiveActivity(snapshot: snap)
    }

    private func syncLiveActivity(snapshot: WidgetSnapshot) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let contentState = VeilLiveActivityAttributes.ContentState(
            serverName: snapshot.serverName,
            isPaused: snapshot.isPaused,
            startedAt: snapshot.connectedSince ?? Date(),
            downBytes: snapshot.downlinkBytes,
            upBytes: snapshot.uplinkBytes
        )
        let content = ActivityContent(state: contentState, staleDate: nil)
        if snapshot.isConnected || snapshot.isPaused {
            if Activity<VeilLiveActivityAttributes>.activities.isEmpty {
                let attrs = VeilLiveActivityAttributes(sessionID: UUID().uuidString)
                _ = try? Activity<VeilLiveActivityAttributes>.request(attributes: attrs, content: content, pushType: nil)
            } else {
                Task {
                    if let current = Activity<VeilLiveActivityAttributes>.activities.first {
                        await current.update(content)
                    }
                }
            }
        } else {
            Task {
                for activity in Activity<VeilLiveActivityAttributes>.activities {
                    await activity.end(content, dismissalPolicy: .immediate)
                }
            }
        }
        #endif
    }
}

private struct AppliedKey: Equatable {
    var routing: RoutingFingerprint
    var logLevel: LogLevel
    var ipv6: Bool
    var mtu: Int
    var tcpStack: TunTcpStack
    var tlsFragment: Bool
    var serverDnsMode: ServerDnsMode
    var customServerDns: String
    var hysteriaKeepAlive: Bool
    var alwaysProxyHosts: [String]
    var activeID: UUID
    var selections: [UUID?]

    @MainActor
    init(store: ServerStore, activeID: UUID) {
        routing = store.settings.routingFingerprint
        logLevel = store.settings.logLevel
        ipv6 = store.settings.ipv6Enabled
        mtu = store.settings.tunnelMTU
        tcpStack = store.settings.tunTcpStack
        tlsFragment = store.settings.tlsFragmentEnabled
        serverDnsMode = store.settings.serverDnsMode
        customServerDns = store.settings.customServerDns
        hysteriaKeepAlive = store.settings.hysteriaKeepAlive
        alwaysProxyHosts = store.settings.alwaysProxyHosts
        self.activeID = activeID
        selections = store.declaredGroups.map(\.selectedID)
    }
}

private final class ObserverToken: @unchecked Sendable {
    var value: NSObjectProtocol?

    func clear() {
        guard let value else { return }
        NotificationCenter.default.removeObserver(value)
        self.value = nil
    }
}
