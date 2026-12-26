import AppIntents
import Foundation
import NetworkExtension

/// App Intents / Siri Shortcuts & Control Center actions for Veil iOS.
struct ToggleVeilVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Veil VPN"
    static let description = IntentDescription("Connects or disconnects the Veil VPN tunnel.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        guard let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }) else {
            return .result()
        }
        if manager.connection.status == .connected || manager.connection.status == .connecting {
            manager.connection.stopVPNTunnel()
        } else {
            try? manager.connection.startVPNTunnel()
        }
        return .result()
    }
}

struct ConnectVeilVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect Veil VPN"
    static let description = IntentDescription("Starts the Veil VPN tunnel.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }) {
            try? manager.connection.startVPNTunnel()
        }
        return .result()
    }
}

struct DisconnectVeilVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Disconnect Veil VPN"
    static let description = IntentDescription("Stops the Veil VPN tunnel.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }) {
            manager.connection.stopVPNTunnel()
        }
        return .result()
    }
}

struct VeilShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleVeilVPNIntent(),
            phrases: [
                "Toggle \(.applicationName)",
                "Toggle \(.applicationName) VPN"
            ],
            shortTitle: "Toggle Veil",
            systemImageName: "shield.lefthalf.filled"
        )
        AppShortcut(
            intent: ConnectVeilVPNIntent(),
            phrases: ["Connect \(.applicationName)"],
            shortTitle: "Connect Veil",
            systemImageName: "bolt.shield.fill"
        )
        AppShortcut(
            intent: DisconnectVeilVPNIntent(),
            phrases: ["Disconnect \(.applicationName)"],
            shortTitle: "Disconnect Veil",
            systemImageName: "shield.slash"
        )
    }
}
