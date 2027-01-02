import SwiftUI

/// Multi-source live log viewer (`All / Tunnel / App / Checks`) with ANSI stripping,
/// automatic secret redaction, severity filtering (`All / Debug / Info / Warning / Error`),
/// and offline `core.log` disk reading (full parity with Veil Android & macOS).
struct LogView: View {
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc
    @Environment(\.dismiss) private var dismiss

    enum Source: String, CaseIterable, Identifiable {
        case all, tunnel, app, checks
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All"
            case .tunnel: return "Tunnel"
            case .app: return "App"
            case .checks: return "Checks"
            }
        }
    }

    @State private var source: Source = .all
    @State private var query = ""
    @State private var minimum: LogLevel = .none
    @State private var follow = true
    @State private var redactSecrets = true
    @State private var diskCoreLog = ""
    @State private var tick = 0

    private var effectiveTunnelLog: String {
        tunnel.isConnected && !tunnel.logs.isEmpty ? tunnel.logs : diskCoreLog
    }

    private var rawCombined: String {
        _ = tick
        switch source {
        case .tunnel:
            return effectiveTunnelLog
        case .app:
            return AppEventLog.shared.appText
        case .checks:
            return AppEventLog.shared.checksText
        case .all:
            let parts = [effectiveTunnelLog, AppEventLog.shared.appText, AppEventLog.shared.checksText]
                .filter { !$0.isEmpty }
            return parts.joined(separator: "\n")
        }
    }

    private var shown: String {
        let cleaned = AppEventLog.stripANSI(rawCombined)
        let filtered = LogFilter.apply(cleaned, query: query, minimum: minimum)
        return redactSecrets ? Redaction.text(filtered) : filtered
    }

    var body: some View {
        let text = shown
        NavigationStack {
            VStack(spacing: 0) {
                Picker(loc("Source"), selection: $source) {
                    ForEach(Source.allCases) { s in
                        Text(loc(s.title)).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.top, 8)

                filterBar(shownCount: count(text), total: count(rawCombined))
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(text.isEmpty ? placeholder : text)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(text.isEmpty ? Color.secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(12)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .onChange(of: text) { _, _ in
                        guard follow else { return }
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                    .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .navigationTitle(loc("Log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(loc("Done")) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = text
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel(loc("Copy"))
                    .disabled(text.isEmpty)

                    ShareLink(item: text) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(text.isEmpty)

                    Button {
                        clearSelectedSource()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(loc("Clear"))
                    .disabled(rawCombined.isEmpty)
                }
            }
            .task {
                tunnel.wantsLog = true
                diskCoreLog = AppEventLog.readCoreLogTail()
                while !Task.isCancelled {
                    if tunnel.isConnected {
                        await tunnel.refreshStatus()
                    } else {
                        diskCoreLog = AppEventLog.readCoreLogTail()
                    }
                    tick &+= 1
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            .onDisappear { tunnel.wantsLog = false }
        }
    }

    private func clearSelectedSource() {
        switch source {
        case .tunnel:
            tunnel.clearLogs()
            diskCoreLog = ""
            try? Data().write(to: AppGroup.logURL, options: .atomic)
        case .app:
            AppEventLog.shared.clearApp()
        case .checks:
            AppEventLog.shared.clearChecks()
        case .all:
            tunnel.clearLogs()
            diskCoreLog = ""
            try? Data().write(to: AppGroup.logURL, options: .atomic)
            AppEventLog.shared.clearApp()
            AppEventLog.shared.clearChecks()
        }
        tick &+= 1
    }

    private var placeholder: String {
        if rawCombined.isEmpty { return loc("No logs yet.") }
        return loc("Nothing matches the filter.")
    }

    private func filterBar(shownCount: Int, total: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(loc("Filter"), text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))

            Menu {
                Picker(loc("Severity"), selection: $minimum) {
                    Text(loc("All")).tag(LogLevel.none)
                    Text(loc("Debug")).tag(LogLevel.debug)
                    Text(loc("Info")).tag(LogLevel.info)
                    Text(loc("Warning")).tag(LogLevel.warning)
                    Text(loc("Error")).tag(LogLevel.error)
                }
                Toggle(loc("Follow"), isOn: $follow)
                Toggle(loc("Redact secrets"), isOn: $redactSecrets)
            } label: {
                Image(systemName: minimum == .none
                      ? "line.3.horizontal.decrease.circle"
                      : "line.3.horizontal.decrease.circle.fill")
            }

            Text(verbatim: "\(shownCount)/\(total)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func count(_ text: String) -> Int {
        text.isEmpty ? 0 : text.split(separator: "\n", omittingEmptySubsequences: true).count
    }
}
