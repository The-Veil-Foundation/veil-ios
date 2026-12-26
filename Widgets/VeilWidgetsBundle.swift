import WidgetKit
import SwiftUI
import AppIntents
import NetworkExtension
#if canImport(ActivityKit)
import ActivityKit
#endif

@main
struct VeilWidgetsBundle: WidgetBundle {
    var body: some Widget {
        VeilStatusWidget()
        if #available(iOS 18.0, *) {
            VeilControlCenterToggle()
        }
        #if canImport(ActivityKit)
        VeilLiveActivityWidget()
        #endif
    }
}

private enum WidgetTheme {
    static let ocean = Color(red: 0.05, green: 0.48, blue: 0.95)
    static let connected = Color(red: 0.16, green: 0.78, blue: 0.45)

    static func accent(for snap: WidgetSnapshot) -> Color {
        if snap.isPaused { return .orange }
        if snap.isConnected { return connected }
        if snap.isConnecting { return .orange }
        return ocean
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, bytes))
    }
}

// MARK: - Interactive Widget Toggle Intent

struct WidgetToggleVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Veil VPN"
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
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Home & Lock Screen Widget

struct VeilTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct VeilTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> VeilTimelineEntry {
        VeilTimelineEntry(
            date: Date(),
            snapshot: WidgetSnapshot(
                isConnected: true,
                serverName: "Amsterdam",
                connectedSince: Date().addingTimeInterval(-3600),
                downlinkBytes: 42_500_000,
                uplinkBytes: 8_100_000
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (VeilTimelineEntry) -> Void) {
        completion(VeilTimelineEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VeilTimelineEntry>) -> Void) {
        let entry = VeilTimelineEntry(date: Date(), snapshot: WidgetSnapshot.load())
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct VeilStatusWidget: Widget {
    let kind: String = "VeilStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VeilTimelineProvider()) { entry in
            VeilStatusWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    widgetBackdrop(for: entry.snapshot)
                }
        }
        .configurationDisplayName("Veil")
        .description("Toggle VPN and switch favorite servers right from your Home or Lock Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }

    @ViewBuilder
    private func widgetBackdrop(for snap: WidgetSnapshot) -> some View {
        let glow = WidgetTheme.accent(for: snap)
        ZStack {
            Color(.systemBackground)
            RadialGradient(
                colors: [glow.opacity(snap.isConnected ? 0.22 : 0.10), .clear],
                center: .topLeading,
                startRadius: 8,
                endRadius: 170
            )
        }
    }
}

struct VeilStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: VeilTimelineEntry

    private var snap: WidgetSnapshot { entry.snapshot }
    private var accent: Color { WidgetTheme.accent(for: snap) }

    private var statusText: String {
        if snap.isPaused { return "Paused" }
        if snap.isConnected { return "Connected" }
        if snap.isConnecting { return "Connecting…" }
        return "Disconnected"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Gauge(value: snap.isConnected ? 1.0 : 0.0) {
                    EmptyView()
                } currentValueLabel: {
                    Image(systemName: snap.isConnected ? "shield.lefthalf.filled" : "shield.slash")
                        .font(.system(size: 19, weight: .semibold))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            }
            .widgetURL(URL(string: "veil://toggle"))

        case .accessoryRectangular:
            HStack(spacing: 10) {
                Image(systemName: snap.isConnected ? "shield.lefthalf.filled" : "shield.slash")
                    .font(.title3.weight(.semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusText)
                        .font(.headline)
                        .widgetAccentable()
                    HStack(spacing: 4) {
                        Text(snap.serverName)
                            .lineLimit(1)
                        if let since = snap.connectedSince, snap.isConnected {
                            Text("·")
                            Text(since, style: .timer)
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .widgetURL(URL(string: "veil://toggle"))

        case .systemMedium:
            HStack(spacing: 14) {
                // Left column: shield + interactive toggle + stats
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        shieldBadge(size: 34, iconSize: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(statusText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)
                            Text(snap.serverName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if snap.isConnected {
                        HStack(spacing: 8) {
                            if let since = snap.connectedSince {
                                Text(since, style: .timer)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(verbatim: "↓ \(WidgetTheme.formatBytes(snap.downlinkBytes))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.bottom, 8)
                    }

                    Button(intent: WidgetToggleVPNIntent()) {
                        HStack(spacing: 5) {
                            Image(systemName: snap.isConnected ? "power" : "bolt.fill")
                                .font(.caption.weight(.bold))
                            Text(snap.isConnected ? "Disconnect" : "Connect")
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accent.opacity(snap.isConnected ? 0.18 : 0.92))
                        )
                        .foregroundStyle(snap.isConnected ? accent : .white)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right column: quick favorite server pills
                VStack(alignment: .leading, spacing: 5) {
                    Text("FAVORITES")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)

                    if snap.favorites.isEmpty {
                        Spacer(minLength: 0)
                        Text("Pin servers to switch here")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    } else {
                        ForEach(snap.favorites.prefix(3)) { fav in
                            let isCurrent = snap.isConnected && snap.serverID == fav.id
                            Link(destination: URL(string: "veil://connect?id=\(fav.id.uuidString)")!) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(isCurrent ? WidgetTheme.connected : Color.secondary.opacity(0.35))
                                        .frame(width: 6, height: 6)
                                    Text(fav.name)
                                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color.primary.opacity(isCurrent ? 0.10 : 0.05))
                                )
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

        default: // .systemSmall
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    shieldBadge(size: 38, iconSize: 18)
                    Spacer()
                    Button(intent: WidgetToggleVPNIntent()) {
                        Image(systemName: snap.isConnected ? "power" : "bolt.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(snap.isConnected ? accent : .white)
                            .frame(width: 30, height: 30)
                            .background(
                                Circle().fill(accent.opacity(snap.isConnected ? 0.18 : 0.92))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)

                Text(statusText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Text(snap.serverName)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.top, 1)

                if let since = snap.connectedSince, snap.isConnected {
                    Text(since, style: .timer)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else {
                    Text("Veil VPN")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func shieldBadge(size: CGFloat, iconSize: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.16))
                .frame(width: size, height: size)
            Image(systemName: snap.isConnected ? "shield.lefthalf.filled" : "shield.slash")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(accent)
        }
    }
}

// MARK: - Control Center Toggle (iOS 18+)

@available(iOS 18.0, *)
struct VeilControlToggleIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Toggle Veil VPN"
    @Parameter(title: "Connected")
    var value: Bool

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let manager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                .providerBundleIdentifier == AppGroup.tunnelBundleIdentifier
        }) {
            if value {
                try? manager.connection.startVPNTunnel()
            } else {
                manager.connection.stopVPNTunnel()
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadControls(ofKind: "dev.local.veil.control.toggle")
        return .result()
    }
}

@available(iOS 18.0, *)
struct VeilControlCenterToggle: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.local.veil.control.toggle") {
            let snap = WidgetSnapshot.load()
            ControlWidgetToggle(
                "Veil",
                isOn: snap.isConnected,
                action: VeilControlToggleIntent()
            ) { isOn in
                Label {
                    Text(isOn ? snap.serverName : "Veil")
                } icon: {
                    Image(systemName: isOn ? "shield.lefthalf.filled" : "shield.slash")
                }
            }
            .tint(snap.isConnected ? WidgetTheme.connected : WidgetTheme.ocean)
        }
        .displayName("Veil VPN")
        .description("Turn Veil VPN on or off from Control Center.")
    }
}

// MARK: - Live Activity & Dynamic Island

#if canImport(ActivityKit)
struct VeilLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VeilLiveActivityAttributes.self) { context in
            let tint: Color = context.state.isPaused ? .orange : WidgetTheme.connected
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(tint.opacity(0.18)).frame(width: 38, height: 38)
                    Image(systemName: context.state.isPaused ? "pause.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.serverName)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(context.state.startedAt, style: .timer)
                            .monospacedDigit()
                        Text("·")
                        Text(verbatim: "↓ \(WidgetTheme.formatBytes(context.state.downBytes))")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Link(destination: URL(string: "veil://disconnect")!) {
                    Image(systemName: "power")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.red)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.red.opacity(0.16)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        } dynamicIsland: { context in
            let tint: Color = context.state.isPaused ? .orange : WidgetTheme.connected
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.isPaused ? "Paused" : "Veil",
                          systemImage: "shield.lefthalf.filled")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(context.state.serverName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(verbatim: "↓ \(WidgetTheme.formatBytes(context.state.downBytes)) · ↑ \(WidgetTheme.formatBytes(context.state.upBytes))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Link(destination: URL(string: "veil://disconnect")!) {
                            Text("Disconnect")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.red.opacity(0.18)))
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(tint)
            } compactTrailing: {
                Text(context.state.startedAt, style: .timer)
                    .font(.caption2.monospacedDigit())
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(tint)
            }
        }
    }
}
#endif
