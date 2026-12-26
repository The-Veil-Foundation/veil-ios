import SwiftUI

/// Categorized Settings hub matching Veil Android's 7-page hierarchy in native
/// iOS Settings / Liquid Glass style.
struct SettingsView: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    var body: some View {
        NavigationStack {
            List {
                if tunnel.hasUnappliedChanges(store: store) {
                    Section {
                        Button {
                            Task { await tunnel.applyChanges(store: store) }
                        } label: {
                            Label(loc("Apply now"), systemImage: "arrow.clockwise.circle")
                                .foregroundStyle(.orange)
                        }
                    } footer: {
                        Text(loc("Changes apply on the next connect or reconnect."))
                    }
                }

                Section {
                    NavigationLink {
                        ConnectionSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("Connection"),
                            subtitle: connectionSubtitle,
                            icon: "bolt.shield.fill",
                            tint: .blue
                        )
                    }
                    NavigationLink {
                        TunnelNetworkSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("Tunnel network"),
                            subtitle: "MTU \(store.settings.tunnelMTU) · \(loc(store.settings.tunTcpStack.title))",
                            icon: "network",
                            tint: .indigo
                        )
                    }
                }

                Section {
                    NavigationLink {
                        AppearanceSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("Appearance"),
                            subtitle: "\(loc(store.settings.appearance.title)) · \(store.settings.language.displayName)",
                            icon: "paintbrush.fill",
                            tint: .purple
                        )
                    }
                    NavigationLink {
                        SubscriptionsSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("Subscriptions"),
                            subtitle: store.settings.autoUpdateSubscriptions
                                ? "\(loc("Every")) \(store.settings.autoUpdateIntervalHours) \(loc("h"))"
                                : loc("Manual"),
                            icon: "arrow.triangle.2.circlepath",
                            tint: .green
                        )
                    }
                    NavigationLink {
                        SpooferView()
                            .veilListAppearance(store.settings.appearance)
                    } label: {
                        settingsRow(
                            title: loc("Spoofer & HWID"),
                            subtitle: loc(store.settings.spooferPreset.title),
                            icon: "person.badge.key.fill",
                            tint: .orange
                        )
                    }
                }

                Section {
                    NavigationLink {
                        DiagnosticsSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("Diagnostics & logs"),
                            subtitle: loc("Speedtest, AI check, routing, logs"),
                            icon: "stethoscope",
                            tint: .teal
                        )
                    }
                    NavigationLink {
                        AboutSettingsPage()
                    } label: {
                        settingsRow(
                            title: loc("About"),
                            subtitle: "v\(AppVersion.current) · Veil Core \(tunnel.coreVersion)",
                            icon: "info.circle.fill",
                            tint: .gray
                        )
                    }
                }
            }
            .listStyle(.insetGrouped)
            .veilListAppearance(store.settings.appearance)
            .navigationTitle(loc("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if store.settings.appearance == .amoled {
                    store.settings.appearance = .dark
                }
            }
        }
    }

    private var connectionSubtitle: String {
        var parts: [String] = []
        if store.settings.onDemandEnabled { parts.append(loc("On-Demand")) }
        if store.settings.autoFailoverEnabled { parts.append(loc("Failover")) }
        return parts.isEmpty ? loc("Startup, On-Demand, profile") : parts.joined(separator: " · ")
    }

    private func settingsRow(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.gradient)
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 1. Connection

private struct ConnectionSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc
    @State private var showRemoveConfirm = false

    var body: some View {
        @Bindable var store = store
        Form {
            Section(loc("Startup & failover")) {
                Toggle(isOn: $store.settings.requireHoldToConnect) {
                    HintLabel(loc("Hold shield to connect"),
                              loc("When off, a single tap on the shield connects or disconnects immediately."))
                }
                .onChange(of: store.settings.requireHoldToConnect) { _, _ in store.save() }
                Toggle(loc("Auto-connect on launch"), isOn: $store.settings.autoConnectOnLaunch)
                    .onChange(of: store.settings.autoConnectOnLaunch) { _, _ in store.save() }
                Toggle(loc("Auto-failover on server failure"), isOn: $store.settings.autoFailoverEnabled)
                    .onChange(of: store.settings.autoFailoverEnabled) { _, _ in store.save() }
                Toggle(loc("Background balancer probes"), isOn: $store.settings.balancerBackgroundProbes)
                    .onChange(of: store.settings.balancerBackgroundProbes) { _, _ in store.save() }
                Toggle(loc("Notify on connect / disconnect"), isOn: $store.settings.notifyOnConnect)
                    .onChange(of: store.settings.notifyOnConnect) { _, on in
                        tunnel.notifyOnConnect = on
                        if on { NotificationManager.requestAuthorization() }
                        store.save()
                    }
            }

            Section(loc("VPN On-Demand")) {
                Toggle(loc("VPN On-Demand"), isOn: $store.settings.onDemandEnabled)
                    .onChange(of: store.settings.onDemandEnabled) { _, _ in store.save() }
                if store.settings.onDemandEnabled {
                    Picker(loc("On-Demand rule"), selection: $store.settings.onDemandMode) {
                        ForEach(OnDemandMode.allCases) { Text(loc($0.title)).tag($0) }
                    }
                    .onChange(of: store.settings.onDemandMode) { _, _ in store.save() }
                }
                Toggle(loc("Include all networks (Kill switch)"), isOn: $store.settings.includeAllNetworks)
                    .onChange(of: store.settings.includeAllNetworks) { _, _ in store.save() }
            }

            Section {
                LabeledContent(loc("Status"),
                               value: tunnel.isInstalled ? loc("Installed") : loc("Not installed"))
                if tunnel.isInstalled {
                    Button(loc("Remove VPN profile"), role: .destructive) {
                        showRemoveConfirm = true
                    }
                }
            } header: {
                Text(loc("VPN profile"))
            } footer: {
                Text(loc("iOS asks you to allow the VPN configuration the first time you connect."))
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("Connection"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(loc("Remove VPN profile?"),
                            isPresented: $showRemoveConfirm,
                            titleVisibility: .visible) {
            Button(loc("Remove"), role: .destructive) {
                Task { await tunnel.removeProfile() }
            }
            Button(loc("Cancel"), role: .cancel) {}
        }
    }
}

// MARK: - 2. Tunnel Network

private struct TunnelNetworkSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    @State private var dnsText = ""
    @State private var proxyHostsText = ""

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                LabeledContent(loc("Mode"), value: loc("Network Extension (all apps)"))
                Picker(loc("TUN TCP stack"), selection: $store.settings.tunTcpStack) {
                    ForEach(TunTcpStack.allCases) { Text(loc($0.title)).tag($0) }
                }
                Toggle(loc("IPv6 inside tunnel"), isOn: $store.settings.ipv6Enabled)
                Stepper(value: $store.settings.tunnelMTU, in: 1280...1500, step: 20) {
                    LabeledContent { Text(verbatim: "\(store.settings.tunnelMTU)") } label: { Text(verbatim: "MTU") }
                }
                LabeledContent(loc("System DNS")) {
                    TextField("1.1.1.1, 8.8.8.8", text: $dnsText)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.numbersAndPunctuation)
                        .onSubmit(commitDNS)
                }
            } header: {
                Text(loc("Interface"))
            } footer: {
                Text(loc("The addresses iOS sends its lookups to. The core answers them with the resolver set in Routing › DNS."))
            }

            Section(loc("Censorship bypass")) {
                Toggle(loc("TLS fragmentation"), isOn: $store.settings.tlsFragmentEnabled)
                Toggle(loc("Hysteria2 keep-alive"), isOn: $store.settings.hysteriaKeepAlive)
                LabeledContent(loc("Always proxy hosts")) {
                    TextField("example.com, …", text: $proxyHostsText)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit(commitProxyHosts)
                }
            }

            Section(loc("Logging")) {
                Picker(selection: $store.settings.logLevel) {
                    ForEach(LogLevel.allCases) { Text(loc($0.title)).tag($0) }
                } label: {
                    HintLabel(loc("Log level"), loc("How much the core writes to the log. Debug is for chasing a problem and is very noisy; warning is enough day to day."))
                }
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("Tunnel network"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            dnsText = store.settings.effectiveDNSServers.joined(separator: ", ")
            proxyHostsText = store.settings.alwaysProxyHosts.joined(separator: ", ")
        }
        .onDisappear {
            commitDNS()
            commitProxyHosts()
            store.save()
        }
    }

    private func commitDNS() {
        let servers = dnsText
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        store.settings.dnsServers = servers
        dnsText = store.settings.effectiveDNSServers.joined(separator: ", ")
    }

    private func commitProxyHosts() {
        let hosts = proxyHostsText
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        store.settings.alwaysProxyHosts = hosts
        proxyHostsText = hosts.joined(separator: ", ")
    }
}

// MARK: - 3. Appearance

private struct AppearanceSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    var body: some View {
        @Bindable var store = store
        Form {
            Section(loc("Theme & language")) {
                Picker(loc("Theme"), selection: Binding(
                    get: { store.settings.appearance },
                    set: { newValue in
                        guard newValue != store.settings.appearance else { return }
                        WindowCrossfade.dissolve {
                            store.settings.appearance = newValue
                            store.save()
                        }
                    }
                )) {
                    ForEach([AppAppearance.system, .light, .dark]) { Text(loc($0.title)).tag($0) }
                }

                if UIApplication.shared.supportsAlternateIcons {
                    Picker(loc("App icon"), selection: $store.settings.appIconChoice) {
                        ForEach(AppIconChoice.allCases) { Text(loc($0.title)).tag($0) }
                    }
                    .onChange(of: store.settings.appIconChoice) { _, choice in
                        store.save()
                        UIApplication.shared.setAlternateIconName(choice.alternateIconName)
                    }
                }

                Picker(loc("Language"), selection: Binding(
                    get: { store.settings.language },
                    set: { language in
                        guard language != store.settings.language else { return }
                        WindowCrossfade.run {
                            store.settings.language = language
                            loc.language = language
                            store.save()
                        }
                    }
                )) {
                    ForEach(AppLanguage.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section(loc("Server list")) {
                Toggle(isOn: $store.settings.autoTags) {
                    HintLabel(loc("Tag servers from their names"),
                              loc("Reads the country, the protocol and words a provider uses — Premium, Trial, Game — out of each node's name and shows them as tags beside the ones you attach yourself. They also filter and group. Off by default, because they are guesses about someone else's naming."))
                }
                .onChange(of: store.settings.autoTags) { _, _ in store.save() }
                Toggle(isOn: $store.settings.showSourcesTab) {
                    HintLabel(loc("Show the Sources tab"),
                              loc("The page that says where the servers came from, what each source returned and what it could not use. Hide it once your subscriptions are set up; everything on it stays available here."))
                }
                .onChange(of: store.settings.showSourcesTab) { _, _ in store.save() }
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("Appearance"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. Subscriptions

private struct SubscriptionsSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle(isOn: $store.settings.autoUpdateSubscriptions) {
                    HintLabel(loc("Auto-update subscriptions"),
                              loc("Re-downloads every source on a timer, so nodes your provider adds or drops appear without you pressing anything."))
                }
                .onChange(of: store.settings.autoUpdateSubscriptions) { _, _ in store.save() }

                if store.settings.autoUpdateSubscriptions {
                    Picker(loc("Check every"), selection: $store.settings.autoUpdateIntervalHours) {
                        ForEach(AppSettings.autoUpdateIntervalChoices(
                            including: store.settings.autoUpdateIntervalHours), id: \.self) { hours in
                            Text(verbatim: "\(hours) \(loc("h"))").tag(hours)
                        }
                    }
                    .onChange(of: store.settings.autoUpdateIntervalHours) { _, _ in store.save() }
                }
            } header: {
                Text(loc("Auto-update"))
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("Subscriptions"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. Diagnostics & Logs

private struct DiagnosticsSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    @State private var report: String?
    @State private var copied = false
    @State private var showLogs = false

    var body: some View {
        Form {
            Section(loc("Network & core tools")) {
                NavigationLink {
                    SpeedtestToolView().veilListAppearance(store.settings.appearance)
                } label: {
                    Label(loc("Speedtest"), systemImage: "gauge.with.dots.needle.67percent")
                }
                NavigationLink {
                    ServiceAvailabilityToolView().veilListAppearance(store.settings.appearance)
                } label: {
                    Label(loc("AI services check"), systemImage: "sparkles")
                }
                NavigationLink {
                    CountryDetectToolView().veilListAppearance(store.settings.appearance)
                } label: {
                    Label(loc("Detect exit countries"), systemImage: "globe.europe.africa")
                }
                NavigationLink {
                    CoreRoutingInspectView()
                } label: {
                    Label(loc("Inspect core routing"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                NavigationLink {
                    TunnelDNSLookupView().veilListAppearance(store.settings.appearance)
                } label: {
                    Label(loc("Tunnel DNS lookup"), systemImage: "magnifyingglass.circle")
                }
            }

            Section(loc("Logs")) {
                Button {
                    showLogs = true
                } label: {
                    Label(loc("Open live logs"), systemImage: "text.alignleft")
                }
            }

            Section {
                if let report {
                    ShareLink(item: report) {
                        Label(loc("Share"), systemImage: "square.and.arrow.up")
                    }
                    Button(copied ? loc("Copied") : loc("Copy"), systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = report
                        copied = true
                    }
                } else {
                    Button(loc("Export diagnostics"), systemImage: "stethoscope") {
                        report = Diagnostics.report(store: store, logText: tunnel.logs)
                    }
                }
            } header: {
                Text(loc("Safe report"))
            } footer: {
                Text(loc("Copies a report with subscription URLs, tokens and IDs removed."))
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("Diagnostics & logs"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showLogs) { LogView() }
    }
}

// MARK: - 6. About

private struct AboutSettingsPage: View {
    @Environment(ServerStore.self) private var store
    @Environment(TunnelController.self) private var tunnel
    @Environment(Loc.self) private var loc

    private static let repository = "The-Veil-Foundation/veil-ios"

    var body: some View {
        Form {
            Section(loc("Versions")) {
                LabeledContent(loc("App version"), value: appVersion)
                LabeledContent(loc("Veil core"),
                               value: tunnel.coreVersion.isEmpty ? "—" : tunnel.coreVersion)
            }
            Section(loc("Links")) {
                Link(loc("GitHub"), destination: URL(string: "https://github.com/\(Self.repository)")!)
                Link(loc("Changelog"),
                     destination: URL(string: "https://github.com/\(Self.repository)/blob/main/CHANGELOG.md")!)
                Link(loc("Report an issue"),
                     destination: URL(string: "https://github.com/\(Self.repository)/issues")!)
            }
        }
        .veilListAppearance(store.settings.appearance)
        .navigationTitle(loc("About"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appVersion: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(AppVersion.current) (\(build))"
    }
}
