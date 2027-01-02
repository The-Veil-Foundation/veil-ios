import SwiftUI
import Charts

/// Native iOS Stats tab matching Veil Android's StatsScreen:
/// 7-day interactive traffic chart, live speeds, `RYNETST1` core telemetry,
/// and a 5-packet loss probe against the selected server.
struct StatsView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var history: [DailyTrafficPoint] = []
    @State private var selectedDay: String?
    @State private var showClearConfirm = false
    @State private var isProbingLoss = false
    @State private var lossResult: (received: Int, sent: Int, avgMs: Int)?

    var body: some View {
        NavigationStack {
            List {
                liveSection
                chartSection
                coreTelemetrySection
                packetLossSection
            }
            .listStyle(.insetGrouped)
            .veilListAppearance(store.settings.appearance)
            .listSectionSpacing(12)
            .navigationTitle(loc("Stats"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { reloadHistory() }
            .onChange(of: tunnel.downlinkBytes) { _, _ in reloadHistory() }
            .confirmationDialog(loc("Clear traffic history?"),
                                isPresented: $showClearConfirm,
                                titleVisibility: .visible) {
                Button(loc("Clear"), role: .destructive) {
                    tunnel.trafficStore.clear()
                    selectedDay = nil
                    reloadHistory()
                }
                Button(loc("Cancel"), role: .cancel) {}
            }
        }
    }

    // MARK: - Live Speed & Session Totals

    private var liveSection: some View {
        Section(loc("Session")) {
            HStack(spacing: 16) {
                speedTile(
                    title: loc("Download"),
                    icon: "arrow.down.circle.fill",
                    tint: .green,
                    speed: formatSpeed(tunnel.downloadSpeedBps),
                    total: ByteFormat.string(tunnel.downlinkBytes)
                )
                Divider()
                speedTile(
                    title: loc("Upload"),
                    icon: "arrow.up.circle.fill",
                    tint: .blue,
                    speed: formatSpeed(tunnel.uploadSpeedBps),
                    total: ByteFormat.string(tunnel.uplinkBytes)
                )
            }
            .padding(.vertical, 4)

            if tunnel.coreStats.vpnDownBytes > 0 || tunnel.coreStats.directDownBytes > 0 {
                LabeledContent(loc("VPN traffic")) {
                    Text(verbatim: "↓ \(ByteFormat.string(Int64(tunnel.coreStats.vpnDownBytes))) · ↑ \(ByteFormat.string(Int64(tunnel.coreStats.vpnUpBytes)))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LabeledContent(loc("Direct traffic")) {
                    Text(verbatim: "↓ \(ByteFormat.string(Int64(tunnel.coreStats.directDownBytes))) · ↑ \(ByteFormat.string(Int64(tunnel.coreStats.directUpBytes)))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func speedTile(title: String, icon: String, tint: Color, speed: String, total: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            Text(speed)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(total)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 7-Day Interactive Traffic Chart

    private var chartSection: some View {
        let weekTotal = history.reduce(Int64(0)) { $0 + $1.totalBytes }
        let picked = history.first { $0.day == selectedDay }

        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(picked.map { shortDayLabel($0.day) } ?? loc("Last 7 days"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(ByteFormat.string(picked?.totalBytes ?? weekTotal))
                            .font(.headline.monospacedDigit())
                    }
                    Spacer()
                    if let picked {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(verbatim: "↓ \(ByteFormat.string(picked.downBytes))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.green)
                            Text(verbatim: "↑ \(ByteFormat.string(picked.upBytes))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.blue)
                        }
                    }
                }

                Chart {
                    ForEach(history) { point in
                        BarMark(
                            x: .value("Day", shortDayLabel(point.day)),
                            y: .value("Download", Double(point.downBytes) / 1_048_576.0)
                        )
                        .foregroundStyle(selectedDay == nil || selectedDay == point.day
                                         ? Color.accentColor
                                         : Color.accentColor.opacity(0.35))
                        .cornerRadius(4)

                        BarMark(
                            x: .value("Day", shortDayLabel(point.day)),
                            y: .value("Upload", Double(point.upBytes) / 1_048_576.0)
                        )
                        .foregroundStyle(selectedDay == nil || selectedDay == point.day
                                         ? Color.green.opacity(0.8)
                                         : Color.green.opacity(0.25))
                        .cornerRadius(4)
                    }
                }
                .chartYAxisLabel("MB")
                .frame(height: 170)
                .chartOverlay { proxy in
                    GeometryReader { _ in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { location in
                                if let label: String = proxy.value(atX: location.x),
                                   let match = history.first(where: { shortDayLabel($0.day) == label }) {
                                    selectedDay = (selectedDay == match.day) ? nil : match.day
                                }
                            }
                    }
                }
            }
            .padding(.vertical, 6)

            if weekTotal > 0 {
                Button(loc("Clear history"), role: .destructive) {
                    showClearConfirm = true
                }
            }
        } header: {
            Text(loc("Traffic history"))
        }
    }

    // MARK: - Core Telemetry (RYNETST1)

    private var coreTelemetrySection: some View {
        let s = tunnel.coreStats
        return Section(loc("Core telemetry")) {
            LabeledContent(loc("Active connections")) {
                Text(verbatim: "\(s.activeConnections) (TCP \(s.tcpActive) · UDP \(s.udpActive))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            LabeledContent(loc("Total TCP / DNS")) {
                Text(verbatim: "\(s.tcpTotal) / \(s.dnsQueries)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            LabeledContent(loc("Proxy loss / TUN drops")) {
                Text(verbatim: String(format: "%.1f%% / %llu", s.packetLossPercent, s.tunDropped))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(s.tunDropped > 0 || s.packetLossPercent > 5 ? .orange : .secondary)
            }
            LabeledContent(loc("Errors")) {
                Text(verbatim: "\(s.totalErrors) (T:\(s.errTimeout) TLS:\(s.errTls) R:\(s.errReset))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(s.totalErrors > 0 ? .orange : .secondary)
            }
        }
    }

    // MARK: - Active 5-Packet Loss Probe

    private var packetLossSection: some View {
        Section {
            Button {
                Task { await runPacketLossProbe() }
            } label: {
                HStack {
                    Label(loc("Run 5-packet loss probe"), systemImage: "waveform.path.ecg")
                    Spacer()
                    if isProbingLoss {
                        ProgressView().controlSize(.small)
                    } else if let res = lossResult {
                        Text(verbatim: "\(res.received)/\(res.sent) · \(res.avgMs) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(res.received == res.sent ? .green : .orange)
                    }
                }
            }
            .disabled(isProbingLoss || store.resolvedActiveServer(for: tunnel.activeServerID ?? store.selectedServerID) == nil)
        } header: {
            Text(loc("Link quality"))
        } footer: {
            Text(loc("Sends 5 consecutive proxy probes to the active or selected server to measure loss and average latency."))
        }
    }

    // MARK: - Helpers

    private func reloadHistory() {
        history = tunnel.trafficStore.lastDays(7)
    }

    private func runPacketLossProbe() async {
        let targetID = tunnel.activeServerID ?? store.selectedServerID
        guard let server = store.resolvedActiveServer(for: targetID) else { return }
        isProbingLoss = true
        defer { isProbingLoss = false }

        let settings = store.settings
        let allServers = store.allServers
        let tune = VeilCoreProfileBuilder.mobileTuneJSON(settings: settings)
        let pingURL = settings.effectivePingURL.absoluteString
        let remarks = server.id.uuidString
        guard let cfgJSON = try? VeilCoreProfileBuilder.mobileProfileJSON(
            active: server, allServers: allServers, settings: settings
        ) else { return }

        let result: (Int, Int, Int) = await Task.detached(priority: .userInitiated) {
            var received = 0
            var totalMs = 0
            let sent = 5
            for _ in 0..<sent {
                if let map = try? VeilCoreBridge.ping(
                    config: cfgJSON,
                    remarks: [remarks],
                    mode: 3,
                    parallel: 1,
                    timeoutMs: 3500,
                    pingURL: pingURL,
                    tune: tune,
                    onResult: { _, _, _ in }
                ), let ms = map[remarks], ms > 0 {
                    received += 1
                    totalMs += ms
                }
            }
            return (received, sent, received > 0 ? totalMs / received : 0)
        }.value

        lossResult = (result.0, result.1, result.2)
        AppEventLog.shared.recordCheck("Packet loss probe (\(server.name)): \(result.0)/\(result.1) avg \(result.2) ms")
    }

    private func formatSpeed(_ bps: Double) -> String {
        if bps < 1024 { return String(format: "%.0f B/s", bps) }
        if bps < 1_048_576 { return String(format: "%.1f KB/s", bps / 1024) }
        return String(format: "%.2f MB/s", bps / 1_048_576)
    }

    private func shortDayLabel(_ isoDay: String) -> String {
        let parts = isoDay.split(separator: "-")
        guard parts.count == 3 else { return isoDay }
        return "\(parts[2]).\(parts[1])"
    }
}
