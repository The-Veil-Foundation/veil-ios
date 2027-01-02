import SwiftUI

/// One-tap redacted diagnostics collector & copier, mirroring `veil-macos`'s
/// `CopyDiagnosticsController` (`idle` → `collecting` → `copied`, auto-reset
/// after 2.5 s) plus `ShareLink` support.
@MainActor
@Observable
final class CopyDiagnosticsController {
    enum Phase: Equatable {
        case idle
        case collecting
        case copied
    }

    private(set) var phase: Phase = .idle
    private(set) var lastReport: String?
    private var resetTask: Task<Void, Never>?

    var isCollecting: Bool { phase == .collecting }

    func collectReport(store: ServerStore, tunnel: TunnelController) async -> String {
        let liveLog = tunnel.logs
        let diskLog: String = await Task.detached(priority: .userInitiated) {
            (try? String(contentsOf: AppGroup.logURL, encoding: .utf8)) ?? ""
        }.value

        let tunnelLog = (tunnel.isConnected && !liveLog.isEmpty) ? liveLog : diskLog
        let appLog = AppEventLog.shared.appText
        let checksLog = AppEventLog.shared.checksText
        let combined = [tunnelLog, appLog, checksLog]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let cleaned = AppEventLog.stripANSI(combined)
        return Diagnostics.report(store: store, logText: cleaned)
    }

    func copy(store: ServerStore, tunnel: TunnelController) {
        guard phase != .collecting else { return }
        resetTask?.cancel()
        phase = .collecting

        Task { @MainActor in
            let report = await collectReport(store: store, tunnel: tunnel)
            lastReport = report
            UIPasteboard.general.string = report
            phase = .copied
            resetTask = Task {
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled {
                    phase = .idle
                }
            }
        }
    }
}

/// Reusable one-tap row/button for copying & sharing a redacted diagnostics report.
struct CopyDiagnosticsButton: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var controller = CopyDiagnosticsController()

    var body: some View {
        Button {
            controller.copy(store: store, tunnel: tunnel)
        } label: {
            HStack {
                Label(title, systemImage: icon)
                if controller.isCollecting {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .disabled(controller.isCollecting)

        if let report = controller.lastReport {
            ShareLink(item: report) {
                Label(loc("Share"), systemImage: "square.and.arrow.up")
            }
        }
    }

    private var title: String {
        switch controller.phase {
        case .idle: return loc("Copy diagnostics")
        case .collecting: return loc("Collecting…")
        case .copied: return loc("Diagnostics copied")
        }
    }

    private var icon: String {
        switch controller.phase {
        case .idle: return "stethoscope"
        case .collecting: return "stethoscope"
        case .copied: return "checkmark.circle.fill"
        }
    }
}
