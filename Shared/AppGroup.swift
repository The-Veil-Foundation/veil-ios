import Foundation

/// Every path the app, tunnel extension, and widgets share.
enum AppGroup {

    /// Must match the App Groups entitlement on all targets.
    static let identifier = "group.dev.local.veil"

    /// Bundle identifier of the packet tunnel provider extension.
    static let tunnelBundleIdentifier = "dev.local.veil.tunnel"

    static let containerURL: URL = {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: identifier)
            ?? FileManager.default.temporaryDirectory
    }()

    /// Where `ServerStore` keeps store.json.
    static let supportDirectory: URL = ensure(containerURL.appendingPathComponent("Veil", isDirectory: true))

    /// geoip.dat / geosite.dat, downloaded by the app, read by Veil Core.
    static let geoDirectory: URL = ensure(supportDirectory.appendingPathComponent("geo", isDirectory: true))

    /// Core log directory (`core.log` is written here by `rv-ios`).
    static let logsDirectory: URL = ensure(supportDirectory.appendingPathComponent("logs", isDirectory: true))

    /// The generated Veil Core profile JSON the tunnel provider boots from.
    static let configURL = supportDirectory.appendingPathComponent("veil-config.json")

    /// Sidecar describing the session the config belongs to (server name, MTU, options…).
    static let sessionURL = supportDirectory.appendingPathComponent("session.json")

    /// Veil Core writes `core.log` inside `logsDirectory`.
    static let logURL = logsDirectory.appendingPathComponent("core.log")

    /// Binary 4 KiB `RYNETST1` shared-memory telemetry file written by `rv-stats`.
    static let statsURL = supportDirectory.appendingPathComponent("veil-stats")

    /// 14-day daily traffic history persisted by `TrafficStatsStore`.
    static let trafficStatsURL = supportDirectory.appendingPathComponent("traffic-stats.json")

    /// Persistent FakeDNS mapping cache.
    static let fakeDnsURL = supportDirectory.appendingPathComponent("fakedns.bin")

    /// Shared snapshot read by Home/Lock/Control Center widgets.
    static let widgetSnapshotURL = supportDirectory.appendingPathComponent("widget-snapshot.json")

    /// Why the tunnel last refused to come up.
    static let lastErrorURL = supportDirectory.appendingPathComponent("last-error.txt")

    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
