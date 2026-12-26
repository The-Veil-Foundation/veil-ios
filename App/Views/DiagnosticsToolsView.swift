import SwiftUI

/// Native iOS diagnostic tools powered directly by `veil-core` (`VeilCoreBridge`):
/// Speedtest, AI Service Availability, Exit Country Detection, Core Routing Inspector,
/// and Tunnel DNS Lookup.
struct DiagnosticsToolsView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    var body: some View {
        Form {
            Section(loc("Network tests")) {
                NavigationLink {
                    SpeedtestToolView()
                } label: {
                    Label(loc("Speedtest"), systemImage: "gauge.with.dots.needle.67percent")
                }
                NavigationLink {
                    ServiceAvailabilityToolView()
                } label: {
                    Label(loc("AI services check"), systemImage: "sparkles")
                }
                NavigationLink {
                    CountryDetectToolView()
                } label: {
                    Label(loc("Detect exit countries"), systemImage: "globe.europe.africa")
                }
            }

            Section(loc("Core inspection")) {
                NavigationLink {
                    CoreRoutingInspectView()
                } label: {
                    Label(loc("Inspect core routing"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                NavigationLink {
                    TunnelDNSLookupView()
                } label: {
                    Label(loc("Tunnel DNS lookup"), systemImage: "magnifyingglass.circle")
                }
            }
        }
        .navigationTitle(loc("Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Speedtest

struct SpeedtestToolView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var isRunning = false
    @State private var phaseLabel = ""
    @State private var progress: Double = 0
    @State private var serverLabel = ""
    @State private var pingMs: Double?
    @State private var jitterMs: Double?
    @State private var downMbps: Double?
    @State private var upMbps: Double?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                if let server = targetServer {
                    LabeledContent(loc("Server"), value: server.name)
                } else {
                    Text(loc("Select a server first.")).foregroundStyle(.secondary)
                }
                if !serverLabel.isEmpty {
                    LabeledContent(loc("Test node"), value: serverLabel)
                }
            }

            if isRunning {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(phaseLabel.isEmpty ? loc("Running…") : phaseLabel)
                            .font(.subheadline.weight(.medium))
                        ProgressView(value: min(max(progress, 0), 1))
                    }
                    .padding(.vertical, 4)
                    Button(loc("Cancel"), role: .destructive) {
                        VeilCoreBridge.speedtestCancel()
                    }
                }
            } else {
                Section {
                    Button {
                        Task { await runSpeedtest() }
                    } label: {
                        Label(loc("Start speedtest"), systemImage: "play.fill")
                    }
                    .disabled(targetServer == nil)
                }
            }

            if pingMs != nil || downMbps != nil || upMbps != nil {
                Section(loc("Results")) {
                    if let pingMs {
                        LabeledContent(loc("Ping"), value: String(format: "%.1f ms", pingMs))
                    }
                    if let jitterMs {
                        LabeledContent(loc("Jitter"), value: String(format: "%.1f ms", jitterMs))
                    }
                    if let downMbps {
                        LabeledContent(loc("Download"), value: String(format: "%.2f Mbps", downMbps))
                    }
                    if let upMbps {
                        LabeledContent(loc("Upload"), value: String(format: "%.2f Mbps", upMbps))
                    }
                }
            }

            if let errorText {
                Section {
                    Text(errorText).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(loc("Speedtest"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            if isRunning { VeilCoreBridge.speedtestCancel() }
        }
    }

    private var targetServer: ProxyConfig? {
        store.resolvedActiveServer(for: tunnel.activeServerID ?? store.selectedServerID)
    }

    private func runSpeedtest() async {
        guard let server = targetServer else { return }
        isRunning = true
        errorText = nil
        progress = 0
        phaseLabel = loc("Selecting test server…")
        pingMs = nil; jitterMs = nil; downMbps = nil; upMbps = nil
        serverLabel = ""
        defer { isRunning = false }

        let settings = store.settings
        let allServers = store.allServers
        let tune = VeilCoreProfileBuilder.mobileTuneJSON(settings: settings)
        let remarks = server.id.uuidString
        guard let cfgJSON = try? VeilCoreProfileBuilder.mobileProfileJSON(
            active: server, allServers: allServers, settings: settings
        ) else {
            errorText = loc("Failed to build profile.")
            return
        }

        VeilCoreBridge.speedtestReset()
        AppEventLog.shared.recordCheck("Speedtest started for \(server.name)")
        let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let raw = try VeilCoreBridge.speedtest(
                    config: cfgJSON,
                    remarks: remarks,
                    tune: tune,
                    onProgress: { phase, value, frac in
                        Task { @MainActor in
                            progress = frac
                            switch phase {
                            case 0: phaseLabel = "Ping…"
                            case 1:
                                phaseLabel = String(format: "Download: %.1f Mbps", value)
                                downMbps = value
                            case 2:
                                phaseLabel = String(format: "Upload: %.1f Mbps", value)
                                upMbps = value
                            default: break
                            }
                        }
                    },
                    onServer: { json in
                        Task { @MainActor in
                            if let data = json.data(using: .utf8),
                               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let srv = obj["server"] as? [String: Any] {
                                let name = srv["name"] as? String ?? ""
                                let city = srv["city"] as? String ?? ""
                                serverLabel = [name, city].filter { !$0.isEmpty }.joined(separator: " · ")
                            }
                        }
                    }
                )
                return .success(raw)
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let raw):
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                pingMs = obj["ping_ms"] as? Double ?? (obj["ping"] as? Double)
                jitterMs = obj["jitter_ms"] as? Double ?? (obj["jitter"] as? Double)
                downMbps = obj["download_mbps"] as? Double ?? (obj["download"] as? Double) ?? downMbps
                upMbps = obj["upload_mbps"] as? Double ?? (obj["upload"] as? Double) ?? upMbps
            }
            AppEventLog.shared.recordCheck(
                String(format: "Speedtest finished: down=%.2f Mbps up=%.2f Mbps ping=%.1f ms",
                       downMbps ?? 0, upMbps ?? 0, pingMs ?? 0)
            )
        case .failure(let err):
            errorText = err.localizedDescription
            AppEventLog.shared.recordCheck("Speedtest failed: \(err.localizedDescription)", level: .error)
        }
    }
}

// MARK: - AI Service Availability (ChatGPT / Claude / Gemini)

struct ServiceAvailabilityToolView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var isChecking = false
    @State private var results: [String: String] = [:]
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                if let server = targetServer {
                    LabeledContent(loc("Server"), value: server.name)
                }
                Button {
                    Task { await runCheck() }
                } label: {
                    HStack {
                        Label(loc("Check ChatGPT, Claude & Gemini"), systemImage: "sparkles")
                        Spacer()
                        if isChecking { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isChecking || targetServer == nil)
            }

            if !results.isEmpty {
                Section(loc("Availability")) {
                    ForEach(results.keys.sorted(), id: \.self) { service in
                        let status = results[service] ?? "unknown"
                        LabeledContent(service.capitalized) {
                            Text(loc(status.capitalized))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(color(for: status))
                        }
                    }
                }
            }

            if let errorText {
                Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle(loc("AI services check"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var targetServer: ProxyConfig? {
        store.resolvedActiveServer(for: tunnel.activeServerID ?? store.selectedServerID)
    }

    private func color(for status: String) -> Color {
        switch status.lowercased() {
        case "open", "available", "ok": return .green
        case "blocked": return .red
        default: return .orange
        }
    }

    private func runCheck() async {
        guard let server = targetServer else { return }
        isChecking = true
        errorText = nil
        defer { isChecking = false }

        let settings = store.settings
        let allServers = store.allServers
        let tune = VeilCoreProfileBuilder.mobileTuneJSON(settings: settings)
        let remarks = server.id.uuidString
        guard let cfgJSON = try? VeilCoreProfileBuilder.mobileProfileJSON(
            active: server, allServers: allServers, settings: settings
        ) else { return }

        let out: Result<[String: String], Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try VeilCoreBridge.services(config: cfgJSON, remarks: remarks, timeoutMs: 10000, tune: tune))
            } catch {
                return .failure(error)
            }
        }.value

        switch out {
        case .success(let map):
            results = map
            AppEventLog.shared.recordCheck("AI services (\(server.name)): \(map)")
        case .failure(let err):
            errorText = err.localizedDescription
            AppEventLog.shared.recordCheck("AI services check failed: \(err.localizedDescription)", level: .error)
        }
    }
}

// MARK: - Exit Country Detection

struct CountryDetectToolView: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    @State private var isRunning = false
    @State private var detected: [UUID: String] = [:]
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                Button {
                    Task { await runDetection() }
                } label: {
                    HStack {
                        Label(loc("Detect exit countries"), systemImage: "globe")
                        Spacer()
                        if isRunning { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isRunning || store.allServers.isEmpty)
            } footer: {
                Text(loc("Probes each server through Veil Core to discover its real exit country."))
            }

            if !detected.isEmpty {
                Section(loc("Detected countries")) {
                    ForEach(store.allServers.filter { detected[$0.id] != nil }) { server in
                        if let code = detected[server.id] {
                            LabeledContent(server.name) {
                                Text(verbatim: "\(NodeFacets.flag(for: code)) \(code)")
                            }
                        }
                    }
                }
            }

            if let errorText {
                Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle(loc("Exit countries"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runDetection() async {
        isRunning = true
        errorText = nil
        defer { isRunning = false }

        let servers = store.allServers.filter { $0.hasEndpoint && VeilCoreProfileBuilder.supports($0) }
        let settings = store.settings
        let tune = VeilCoreProfileBuilder.mobileTuneJSON(settings: settings)
        let dial = VeilCoreProfileBuilder.dialContext(settings: settings, allServers: servers)
        let profiles: [[String: Any]] = servers.map { s in
            var obj = VeilCoreProfileBuilder.singleProfileObject(for: s, balancerStrategy: settings.balancerStrategy, dial: dial)
            obj["remarks"] = s.id.uuidString
            return obj
        }
        guard let data = try? JSONSerialization.data(withJSONObject: profiles) else { return }
        let cfgJSON = String(decoding: data, as: UTF8.self)
        let remarks = servers.map { $0.id.uuidString }

        let out: Result<[String: String], Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try VeilCoreBridge.countries(config: cfgJSON, remarks: remarks, parallel: 8, timeoutMs: 5000, tune: tune))
            } catch {
                return .failure(error)
            }
        }.value

        switch out {
        case .success(let map):
            var byID: [UUID: String] = [:]
            for (k, v) in map {
                if let id = UUID(uuidString: k) { byID[id] = v }
            }
            detected = byID
            AppEventLog.shared.recordCheck("Detected exit countries for \(byID.count) servers")
        case .failure(let err):
            errorText = err.localizedDescription
            AppEventLog.shared.recordCheck("Country detection failed: \(err.localizedDescription)", level: .error)
        }
    }
}

// MARK: - Core Routing Inspector (`rv_routing`)

struct CoreRoutingInspectView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var jsonText = ""

    var body: some View {
        ScrollView {
            Text(jsonText.isEmpty ? loc("No active profile.") : jsonText)
                .font(.system(.caption2, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding()
        }
        .navigationTitle(loc("Core routing"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = jsonText
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(jsonText.isEmpty)
                ShareLink(item: jsonText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(jsonText.isEmpty)
            }
        }
        .task { await inspect() }
    }

    private func inspect() async {
        let targetID = tunnel.activeServerID ?? store.selectedServerID
        guard let server = store.resolvedActiveServer(for: targetID),
              let cfg = try? store.mobileProfileJSON(activeID: targetID) else { return }
        let opts = store.mobileOptionsJSON()
        let remarks = server.id.uuidString
        let raw = await Task.detached(priority: .userInitiated) {
            VeilCoreBridge.routing(config: cfg, profile: remarks, options: opts)
        }.value
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            jsonText = String(decoding: pretty, as: UTF8.self)
        } else {
            jsonText = raw
        }
    }
}

// MARK: - Tunnel DNS Lookup

struct TunnelDNSLookupView: View {
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var hostname = "example.com"
    @State private var resolvedIP: String?
    @State private var isResolving = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                TextField("example.com", text: $hostname)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                Button {
                    Task { await lookup() }
                } label: {
                    HStack {
                        Label(loc("Resolve through tunnel"), systemImage: "magnifyingglass")
                        Spacer()
                        if isResolving { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(!tunnel.isConnected || hostname.trimmingCharacters(in: .whitespaces).isEmpty || isResolving)
            } footer: {
                if !tunnel.isConnected {
                    Text(loc("Connect the VPN first to query the active core resolver."))
                }
            }

            if let resolvedIP {
                Section(loc("Result")) {
                    LabeledContent(hostname, value: resolvedIP)
                        .textSelection(.enabled)
                }
            }
            if let errorText {
                Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle(loc("DNS lookup"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func lookup() async {
        let host = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        isResolving = true
        errorText = nil
        resolvedIP = nil
        defer { isResolving = false }
        if let ip = await tunnel.resolveHost(host) {
            resolvedIP = ip
            AppEventLog.shared.recordCheck("DNS lookup \(host) -> \(ip)")
        } else {
            errorText = loc("No answer from tunnel resolver.")
            AppEventLog.shared.recordCheck("DNS lookup failed for \(host)", level: .warn)
        }
    }
}
