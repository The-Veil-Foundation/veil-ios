import Foundation
import AppIntents
import NetworkExtension
#if canImport(WidgetKit)
import WidgetKit
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Shared snapshot persisted in the App Group for Home/Lock/Control Center widgets.
struct WidgetFavorite: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    var isConnected: Bool = false
    var isConnecting: Bool = false
    var isPaused: Bool = false
    var serverID: UUID?
    var serverName: String = "Veil"
    var connectedSince: Date?
    var downlinkBytes: Int64 = 0
    var uplinkBytes: Int64 = 0
    var favorites: [WidgetFavorite] = []
    var updatedAt: Date = Date()

    func save(to url: URL = AppGroup.widgetSnapshotURL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL = AppGroup.widgetSnapshotURL) -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return snap
    }
}

#if canImport(ActivityKit)
struct VeilLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var serverName: String
        var isPaused: Bool
        var startedAt: Date
        var downBytes: Int64
        var upBytes: Int64
    }

    var sessionID: String
}
#endif

/// Shared toggle intent used by both Siri Shortcuts (`Veil`) and interactive
/// Home/Lock Screen widgets (`VeilWidgets`) — single source of truth.
struct ToggleVeilVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Veil VPN"
    static let description = IntentDescription("Connects or disconnects the Veil VPN tunnel.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }) {
            if manager.connection.status == .connected || manager.connection.status == .connecting {
                manager.connection.stopVPNTunnel()
            } else {
                try? manager.connection.startVPNTunnel()
            }
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        return .result()
    }
}
