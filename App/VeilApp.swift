import SwiftUI

@main
struct VeilApp: App {
    @State private var store = ServerStore()
    @State private var tunnel = TunnelController()
    @State private var pinger = PingTester()
    @State private var loc = Loc()
    @State private var backdrop = MenuBackdrop()
    @State private var pendingImportText: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(pendingImportText: $pendingImportText)
                .environment(store)
                .environment(tunnel)
                .environment(pinger)
                .environment(loc)
                .environment(backdrop)
                .preferredColorScheme(colorScheme)
                .environment(\.layoutDirection, loc.isRTL ? .rightToLeft : .leftToRight)
                .task { await bootstrap() }
                .onOpenURL { url in handleDeepLink(url) }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        backdrop.reset()
                        tunnel.setQuiet(true)
                        return
                    }
                    tunnel.setQuiet(false)
                    Task { await refreshInBackground() }
                }
        }
    }

    private func bootstrap() async {
        ThemeDissolve.warmUp()
        tunnel.bind(store: store)
        loc.language = store.settings.language
        tunnel.notifyOnConnect = store.settings.notifyOnConnect
        TunnelController.lastActiveID = store.selectedServerID
        if store.settings.notifyOnConnect {
            NotificationManager.requestAuthorization()
        }

        await tunnel.loadManager()
        tunnel.publishWidgetSnapshot()
        await refreshInBackground()

        if store.settings.autoConnectOnLaunch, !tunnel.isConnected,
           let id = store.selectedServerID, store.canRun(id) {
            await tunnel.connect(to: id, store: store)
        }
    }

    private func refreshInBackground() async {
        await SubscriptionService.refreshDue(store)
        await CommunityListManager.shared.refreshDue(store.settings)
        if store.routingNeedsGeoAssets, !GeoAssetManager.shared.hasAssets,
           !GeoAssetManager.shared.isDownloading {
            await GeoAssetManager.shared.download(source: store.settings.geoSource,
                                                  customGeoip: store.settings.customGeoipURL,
                                                  customGeosite: store.settings.customGeositeURL)
        }
    }

    private func handleDeepLink(_ url: URL) {
        let raw = url.absoluteString
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "veil" {
            let host = url.host?.lowercased() ?? ""
            switch host {
            case "connect":
                let queryID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "id" })?.value
                let pathID = url.pathComponents.dropFirst().first
                if let idStr = queryID ?? pathID,
                   let id = UUID(uuidString: idStr), store.canRun(id) {
                    store.select(id)
                    Task { await tunnel.connect(to: id, store: store) }
                } else if let id = store.selectedServerID, store.canRun(id) {
                    Task { await tunnel.connect(to: id, store: store) }
                }
                return

            case "disconnect":
                tunnel.disconnect()
                return

            case "toggle":
                if tunnel.isConnected {
                    tunnel.disconnect()
                } else if let id = store.selectedServerID, store.canRun(id) {
                    Task { await tunnel.connect(to: id, store: store) }
                }
                return

            case "add", "import":
                if let sub = AddInputClassifier.subscriptionFromDeepLink(raw) {
                    pendingImportText = sub
                    return
                }
                if let queryURL = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "url" || $0.name == "link" })?.value,
                   !queryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pendingImportText = queryURL
                    return
                }
                // Strip `veil://add/` or `veil://import/` prefix for wrapped share links or raw URLs.
                let prefix = "veil://\(host)/"
                if raw.prefix(prefix.count).lowercased() == prefix {
                    let payload = String(raw.dropFirst(prefix.count))
                    let decoded = payload.removingPercentEncoding ?? payload
                    if !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pendingImportText = decoded
                        return
                    }
                }
                return

            default:
                return
            }
        }
        // Any direct share link (vless://, vmess://, trojan://, etc.) opens AddView pre-filled.
        pendingImportText = raw
    }

    private var colorScheme: ColorScheme? {
        switch store.settings.appearance {
        case .system: return nil
        case .light:  return .light
        case .dark, .amoled: return .dark
        }
    }
}

extension View {
    /// Pitch-black OLED dark surface for `.dark` (and legacy `.amoled`).
    @ViewBuilder
    func veilListAppearance(_ appearance: AppAppearance) -> some View {
        switch appearance {
        case .dark, .amoled:
            self
                .scrollContentBackground(.hidden)
                .background(Color.black.ignoresSafeArea())
                .listRowBackground(Color(white: 0.05))
        case .system, .light:
            self
        }
    }
}

/// Native 4-5 tab Liquid Glass navigation: Servers, Stats, (optional Sources), Routing, Settings.
struct RootView: View {
    @Environment(ServerStore.self) private var store
    @Environment(Loc.self) private var loc
    @Environment(MenuBackdrop.self) private var backdrop

    @Binding var pendingImportText: String?

    enum Tab: Hashable { case servers, stats, sources, routing, settings }
    @State private var tab: Tab = .servers

    var body: some View {
        TabView(selection: $tab) {
            ContentView()
                .tabItem { Label(loc("Servers"), systemImage: "server.rack") }
                .tag(Tab.servers)
            StatsView()
                .tabItem { Label(loc("Stats"), systemImage: "chart.bar.xaxis") }
                .tag(Tab.stats)
            if store.settings.showSourcesTab {
                SourcesView()
                    .tabItem { Label(loc("Sources"), systemImage: "square.stack.3d.up") }
                    .tag(Tab.sources)
            }
            RoutingView()
                .tabItem { Label(loc("Routing"), systemImage: "arrow.triangle.branch") }
                .tag(Tab.routing)
            SettingsView()
                .tabItem { Label(loc("Settings"), systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .background(store.settings.appearance == .amoled ? Color.black.ignoresSafeArea() : nil)
        .sheet(isPresented: Binding(
            get: { pendingImportText != nil },
            set: { if !$0 { pendingImportText = nil } }
        )) {
            AddView(initialText: pendingImportText ?? "")
        }
        .blur(radius: backdrop.isOpen ? 24 : 0, opaque: true)
        .animation(.easeOut(duration: 0.25), value: backdrop.isOpen)
    }
}
