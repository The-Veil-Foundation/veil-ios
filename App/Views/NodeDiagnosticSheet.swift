import SwiftUI

/// Per-node diagnostic sheet launched from a server's context menu.
/// Supports **Check exit country** (and persists the verified country to `NodeAnnotation`)
/// and **Speed test** with live ping/download/upload progress via `VeilCoreBridge`.
struct NodeDiagnosticSheet: View {
    struct Request: Identifiable {
        let id = UUID()
        let server: ProxyConfig
        let mode: Mode

        enum Mode {
            case country
            case speed
        }
    }

    let request: Request

    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc
    @Environment(\.dismiss) private var dismiss

    @State private var isRunning = true
    @State private var phaseText: String = ""
    @State private var fraction: Double = 0
    @State private var speedServer: String?
    @State private var livePing: Double?
    @State private var liveDownload: Double?
    @State private var liveUpload: Double?
    @State private var detectedCountry: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: request.mode == .speed ? "speedometer" : "globe")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            let custom = store.annotation(for: request.server.id).nameOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
                            Text((custom?.isEmpty == false) ? custom! : request.server.name)
                                .font(.headline)
                                .lineLimit(2)
                            Text(verbatim: "\(request.server.proto.rawValue.uppercased()) · \(request.server.address):\(request.server.port)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if request.mode == .speed {
                    speedSection
                } else {
                    countrySection
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .veilListAppearance(store.settings.appearance)
            .navigationTitle(request.mode == .speed ? loc("Speed test") : loc("Check exit country"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(loc("Done")) {
                        if request.mode == .speed {
                            VeilCoreBridge.speedtestCancel()
                        }
                        dismiss()
                    }
                }
                if !isRunning {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(loc("Retry")) {
                            Task { await runProbe() }
                        }
                    }
                }
            }
            .task {
                await runProbe()
            }
            .onDisappear {
                if isRunning && request.mode == .speed {
                    VeilCoreBridge.speedtestCancel()
                }
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var speedSection: some View {
        Section {
            if isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(phaseText.isEmpty ? loc("Starting…") : phaseText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        ProgressView()
                    }
                    ProgressView(value: min(max(fraction, 0), 1))
                }
                .padding(.vertical, 4)
            }

            if let speedServer {
                LabeledContent(loc("Server"), value: speedServer)
                    .font(.callout)
            }
            if let livePing {
                LabeledContent(loc("Ping"), value: String(format: "%.0f ms", livePing))
                    .monospacedDigit()
            }
            if let liveDownload {
                LabeledContent(loc("Download"), value: String(format: "%.1f Mbps", liveDownload))
                    .monospacedDigit()
            }
            if let liveUpload {
                LabeledContent(loc("Upload"), value: String(format: "%.1f Mbps", liveUpload))
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var countrySection: some View {
        Section {
            if isRunning {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(loc("Checking exit country…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else if let code = detectedCountry {
                HStack(spacing: 12) {
                    Text(NodeFacets.flag(for: code))
                        .font(.largeTitle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NodeFacets.countryName(for: code))
                            .font(.headline)
                        Text(code)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func runProbe() async {
        isRunning = true
        errorMessage = nil
        fraction = 0
        speedServer = nil
        livePing = nil
        liveDownload = nil
        liveUpload = nil
        detectedCountry = nil

        let server = request.server
        let settings = store.settings
        let allServers = store.allServers
        let configJSON: String
        do {
            configJSON = try VeilCoreProfileBuilder.mobileProfileJSON(
                active: server,
                allServers: allServers,
                settings: settings
            )
        } catch {
            errorMessage = error.localizedDescription
            isRunning = false
            return
        }

        let remark = server.id.uuidString
        let tuneJSON = VeilCoreProfileBuilder.mobileTuneJSON(settings: settings)

        switch request.mode {
        case .country:
            let outcome: Result<String?, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let map = try VeilCoreBridge.countries(
                        config: configJSON,
                        remarks: [remark],
                        parallel: 1,
                        timeoutMs: 8000,
                        tune: tuneJSON
                    )
                    return .success(map[remark])
                } catch {
                    return .failure(error)
                }
            }.value

            switch outcome {
            case .success(let code):
                if let code, !code.isEmpty {
                    let normalized = code.uppercased()
                    detectedCountry = normalized
                    store.settings.nodeAnnotations[server.id, default: NodeAnnotation()].exitCountry = normalized
                    store.save()
                    AppEventLog.shared.recordCheck("Exit country for \(server.name): \(normalized)")
                } else {
                    errorMessage = loc("Could not determine exit country.")
                }
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
            isRunning = false

        case .speed:
            VeilCoreBridge.speedtestReset()
            let outcome: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let raw = try VeilCoreBridge.speedtest(
                        config: configJSON,
                        remarks: remark,
                        tune: tuneJSON,
                        onProgress: { phase, value, frac in
                            Task { @MainActor in
                                self.fraction = frac
                                switch phase {
                                case 0:
                                    self.phaseText = loc("Measuring latency…")
                                    if value > 0 { self.livePing = value }
                                case 1:
                                    self.phaseText = loc("Testing download…")
                                    self.liveDownload = value
                                case 2:
                                    self.phaseText = loc("Testing upload…")
                                    self.liveUpload = value
                                default:
                                    break
                                }
                            }
                        },
                        onServer: { serverJSON in
                            if let data = serverJSON.data(using: .utf8),
                               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                let name = (obj["name"] as? String) ?? (obj["city"] as? String) ?? ""
                                let country = (obj["country"] as? String) ?? ""
                                let label = [name, country].filter { !$0.isEmpty }.joined(separator: ", ")
                                if !label.isEmpty {
                                    Task { @MainActor in self.speedServer = label }
                                }
                            }
                        }
                    )
                    return .success(raw)
                } catch {
                    return .failure(error)
                }
            }.value

            switch outcome {
            case .success(let raw):
                if let data = raw.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let p = obj["ping_ms"] as? Double { livePing = p }
                    if let d = obj["download_mbps"] as? Double { liveDownload = d }
                    if let u = obj["upload_mbps"] as? Double { liveUpload = u }
                    if let p = livePing, let d = liveDownload, let u = liveUpload {
                        AppEventLog.shared.recordCheck(
                            String(format: "Speedtest %@: %.0f ms · ↓ %.1f · ↑ %.1f Mbps",
                                   server.name, p, d, u)
                        )
                    }
                }
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
            isRunning = false
        }
    }
}
