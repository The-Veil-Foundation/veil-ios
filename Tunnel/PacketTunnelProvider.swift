import Foundation
import NetworkExtension
import Network
import os

/// Full VPN tunnel powered by Rust `veil-core` (`rv-ios` via `VeilCoreBridge`).
///
/// Packet path: iOS routing table -> utun fd -> `rv-tun` -> `rv-core` -> proxy outbound.
/// Supports hot `rv_reconfigure` without dropping the utun, `rv_network_changed`
/// on Wi-Fi <-> cellular handovers, Pause/Resume, and `on_failing` failover signals.
final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {

    private let log = Logger(subsystem: "dev.local.veil", category: "tunnel")
    private let stateQueue = DispatchQueue(label: "dev.local.veil.tunnel.state")

    private var session = TunnelSession()
    private var startedAt: Date?
    private var lastError: String?
    private var paused = false
    private var failoverRequested = false
    private var tunFileDescriptor: Int32 = -1
    private var coreHandle: VeilCoreBridge.TunnelHandle?

    private var pathMonitor: NWPathMonitor?
    private var hasSeenInitialPath = false
    private var networkChangeWorkItem: DispatchWorkItem?

    // MARK: - Lifecycle

    override func startTunnel(options: [String: NSObject]?,
                              completionHandler: @escaping (Error?) -> Void) {
        let completion = UncheckedSendable(completionHandler)
        Task {
            do {
                try? FileManager.default.removeItem(at: AppGroup.lastErrorURL)

                let session = TunnelSession.load()
                let configJSON = try TunnelConfigWriter.loadConfig()

                try await setTunnelNetworkSettings(Self.makeNetworkSettings(session))

                guard let fd = VeilCoreBridge.tunFileDescriptor() else {
                    throw TunnelError.noTunDescriptor
                }
                log.info("utun descriptor: \(fd, privacy: .public)")

                try stateQueue.sync {
                    self.session = session
                    self.tunFileDescriptor = fd
                    self.paused = false
                    self.failoverRequested = false
                    try self.startCoreLocked(configJSON: configJSON, truncateLog: true)
                    self.startedAt = Date()
                }

                startPathMonitor()
                completion.value(nil)
            } catch {
                stateQueue.sync { self.lastError = error.localizedDescription }
                try? Data(error.localizedDescription.utf8)
                    .write(to: AppGroup.lastErrorURL, options: .atomic)
                log.error("startTunnel failed: \(error.localizedDescription, privacy: .public)")
                completion.value(error)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason,
                             completionHandler: @escaping () -> Void) {
        log.info("stopTunnel: \(reason.rawValue, privacy: .public)")
        stopPathMonitor()
        stateQueue.sync {
            stopCoreLocked()
            startedAt = nil
            paused = false
            failoverRequested = false
            tunFileDescriptor = -1
        }
        completionHandler()
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        stateQueue.sync {
            networkChangeWorkItem?.cancel()
            networkChangeWorkItem = nil
            VeilCoreBridge.setQuiet(true)
        }
        completionHandler()
    }

    override func wake() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            VeilCoreBridge.setQuiet(false)
            self.coreHandle?.networkChanged(dnsServers: self.session.dnsServers)
        }
    }

    // MARK: - Core control

    private func startCoreLocked(configJSON: String, truncateLog: Bool) throws {
        if truncateLog {
            try? FileManager.default.createDirectory(at: AppGroup.logsDirectory, withIntermediateDirectories: true)
            try? Data().write(to: AppGroup.logURL, options: .atomic)
        }

        VeilCoreBridge.setEnglish(session.isEnglish)

        let handle = try VeilCoreBridge.start(
            fd: tunFileDescriptor,
            config: configJSON,
            profile: session.profileRemarks,
            hosts: "{}",
            mtu: Int32(session.mtu),
            geoDir: AppGroup.geoDirectory.path,
            options: session.optionsJSON,
            onExit: { [weak self] reason in
                self?.stateQueue.async {
                    guard let self, !self.paused else { return }
                    self.lastError = reason
                    self.log.error("veil-core exited unexpectedly: \(reason, privacy: .public)")
                    self.scheduleAutoRestartLocked(after: 2.0)
                }
            },
            onFailing: { [weak self] in
                self?.stateQueue.async {
                    self?.failoverRequested = true
                    self?.log.warning("veil-core reported active server failing")
                }
            }
        )
        coreHandle = handle
        lastError = nil
        log.info("veil-core \(VeilCoreBridge.version(), privacy: .public) running")
    }

    private func stopCoreLocked() {
        coreHandle?.stop()
        coreHandle = nil
    }

    private func scheduleAutoRestartLocked(after delay: TimeInterval) {
        networkChangeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.paused, self.tunFileDescriptor >= 0 else { return }
            self.reasserting = true
            defer { self.reasserting = false }
            self.stopCoreLocked()
            do {
                self.session = TunnelSession.load()
                let configJSON = try TunnelConfigWriter.loadConfig()
                try self.startCoreLocked(configJSON: configJSON, truncateLog: false)
            } catch {
                self.lastError = error.localizedDescription
                self.log.error("auto-restart failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        networkChangeWorkItem = item
        stateQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func reloadCoreLocked() {
        guard tunFileDescriptor >= 0 else { return }
        let before = session
        let next = TunnelSession.load()
        session = next
        failoverRequested = false

        if !next.sameNetwork(as: before) {
            reapplyNetworkSettingsLocked()
        }

        do {
            let configJSON = try TunnelConfigWriter.loadConfig()
            if !paused, let handle = coreHandle, handle.isActive {
                try handle.reconfigure(
                    config: configJSON,
                    profile: next.profileRemarks,
                    hosts: "{}",
                    geoDir: AppGroup.geoDirectory.path,
                    options: next.optionsJSON
                )
                lastError = nil
                log.info("hot-reconfigured veil-core to \(next.serverName, privacy: .public)")
            } else if !paused {
                reasserting = true
                defer { reasserting = false }
                stopCoreLocked()
                try startCoreLocked(configJSON: configJSON, truncateLog: false)
            }
        } catch {
            lastError = error.localizedDescription
            log.error("reconfigure failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Network settings

    private static func makeNetworkSettings(_ session: TunnelSession) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: session.serverAddress)
        settings.mtu = NSNumber(value: session.mtu)

        let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        ipv4.excludedRoutes = session.excludedAddresses
            .filter { !$0.contains(":") }
            .map { NEIPv4Route(destinationAddress: $0, subnetMask: "255.255.255.255") }
            + session.excludedRanges.compactMap(Self.ipv4Route)
        settings.ipv4Settings = ipv4

        if session.ipv6Enabled {
            let ipv6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"],
                                      networkPrefixLengths: [126])
            ipv6.includedRoutes = [NEIPv6Route.default()]
            // Exclude literal IPv6 server addresses as /128 as well as LAN ranges.
            let v6Servers = session.excludedAddresses
                .filter { $0.contains(":") }
                .map { NEIPv6Route(destinationAddress: $0, networkPrefixLength: 128) }
            ipv6.excludedRoutes = v6Servers + session.excludedRanges.compactMap(Self.ipv6Route)
            settings.ipv6Settings = ipv6
        }

        let dns = NEDNSSettings(servers: session.dnsServers)
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        return settings
    }

    private func reapplyNetworkSettingsLocked() {
        let settings = Self.makeNetworkSettings(session)
        setTunnelNetworkSettings(settings) { [log] error in
            if let error {
                log.error("re-applying routes: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func ipv4Route(_ cidr: String) -> NEIPv4Route? {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, !cidr.contains(":"),
              let length = Int(parts[1]), (0...32).contains(length) else { return nil }
        let bits: UInt32 = length == 0 ? 0 : ~UInt32(0) << (32 - length)
        let mask = [24, 16, 8, 0].map { String((bits >> UInt32($0)) & 0xff) }.joined(separator: ".")
        return NEIPv4Route(destinationAddress: String(parts[0]), subnetMask: mask)
    }

    private static func ipv6Route(_ cidr: String) -> NEIPv6Route? {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, cidr.contains(":"),
              let length = Int(parts[1]), (0...128).contains(length) else { return nil }
        return NEIPv6Route(destinationAddress: String(parts[0]),
                           networkPrefixLength: NSNumber(value: length))
    }

    // MARK: - Path monitoring

    private func startPathMonitor() {
        stopPathMonitor()
        let monitor = NWPathMonitor()
        stateQueue.sync { hasSeenInitialPath = false }
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if !self.hasSeenInitialPath {
                self.hasSeenInitialPath = true
                return
            }
            guard path.status == .satisfied else { return }
            self.scheduleNetworkChanged(after: 1.0)
        }
        monitor.start(queue: stateQueue)
        stateQueue.sync { pathMonitor = monitor }
    }

    private func stopPathMonitor() {
        stateQueue.sync {
            networkChangeWorkItem?.cancel()
            networkChangeWorkItem = nil
            pathMonitor?.cancel()
            pathMonitor = nil
        }
    }

    private func scheduleNetworkChanged(after delay: TimeInterval) {
        networkChangeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.paused else { return }
            self.log.info("network path updated: notifying veil-core")
            self.coreHandle?.networkChanged(dnsServers: self.session.dnsServers)
        }
        networkChangeWorkItem = item
        stateQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - App <-> Extension IPC

    override func handleAppMessage(_ messageData: Data,
                                   completionHandler: ((Data?) -> Void)?) {
        let request = TunnelRequest.decode(messageData) ?? TunnelRequest(.status)
        stateQueue.async { [weak self] in
            guard let self else {
                completionHandler?(nil)
                return
            }
            switch request.command {
            case .status:
                break
            case .reload:
                self.reloadCoreLocked()
            case .pause:
                if !self.paused {
                    self.paused = true
                    self.stopCoreLocked()
                }
            case .resume:
                if self.paused, self.tunFileDescriptor >= 0 {
                    self.paused = false
                    do {
                        let configJSON = try TunnelConfigWriter.loadConfig()
                        try self.startCoreLocked(configJSON: configJSON, truncateLog: false)
                    } catch {
                        self.lastError = error.localizedDescription
                    }
                }
            case .setQuiet:
                VeilCoreBridge.setQuiet(request.quiet)
            case .clearLog:
                VeilCoreBridge.flushLog()
                try? Data().write(to: AppGroup.logURL, options: .atomic)
            case .resolveHost:
                let ip = request.host.flatMap { self.coreHandle?.resolveHost($0) }
                var status = self.buildStatusLocked(includeLog: false)
                status.resolvedIP = ip
                completionHandler?(status.encoded())
                return
            }
            let status = self.buildStatusLocked(includeLog: request.includeLog)
            completionHandler?(status.encoded())
        }
    }

    private func buildStatusLocked(includeLog: Bool) -> TunnelStatus {
        if includeLog {
            VeilCoreBridge.flushLog()
        }
        let stats = StatsReader.read()
        var status = TunnelStatus()
        status.running = (coreHandle?.isActive == true) && !paused
        status.paused = paused
        status.coreVersion = VeilCoreBridge.version()
        status.serverName = session.serverName
        status.uplinkBytes = Int64(stats.upBytes)
        status.downlinkBytes = Int64(stats.downBytes)
        status.startedAt = startedAt
        status.lastError = lastError
        status.stats = stats
        status.failoverRequested = failoverRequested
        if failoverRequested {
            failoverRequested = false
        }
        if includeLog {
            status.log = Self.readLogTail(url: AppGroup.logURL, maxBytes: 32 * 1024)
        }
        return status
    }

    private static func readLogTail(url: URL, maxBytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        var text = String(decoding: data, as: UTF8.self)
        if offset > 0, let nl = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: nl)...])
        }
        return text
    }
}

private enum TunnelError: LocalizedError {
    case noTunDescriptor

    var errorDescription: String? {
        switch self {
        case .noTunDescriptor:
            return "Could not locate the utun file descriptor."
        }
    }
}

private struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
