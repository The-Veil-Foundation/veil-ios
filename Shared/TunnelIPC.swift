import Foundation

/// Wire format for `NETunnelProviderSession.sendProviderMessage`.
enum TunnelCommand: String, Codable {
    /// Current core state + counters (+ log tail when requested).
    case status
    /// Hot-reconfigure `veil-core` in place without dropping the utun.
    case reload
    /// Pause the core while keeping the session clock alive.
    case pause
    /// Resume a paused core.
    case resume
    /// Notify the core whether the UI is backgrounded (saves battery).
    case setQuiet
    /// Truncate the core log.
    case clearLog
    /// Resolve a hostname through the running tunnel core.
    case resolveHost
}

struct TunnelRequest: Codable {
    var command: TunnelCommand
    var includeLog: Bool = false
    var quiet: Bool = false
    var host: String?

    init(_ command: TunnelCommand,
         includeLog: Bool = false,
         quiet: Bool = false,
         host: String? = nil) {
        self.command = command
        self.includeLog = includeLog
        self.quiet = quiet
        self.host = host
    }

    func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    static func decode(_ data: Data) -> TunnelRequest? {
        try? JSONDecoder().decode(TunnelRequest.self, from: data)
    }
}

struct ObservedOutbound: Codable, Equatable {
    var tag: String
    var alive: Bool
    var delay: Int64
}

struct TunnelStatus: Codable {
    var running: Bool = false
    var paused: Bool = false
    var coreVersion: String = ""
    var serverName: String = ""
    var uplinkBytes: Int64 = 0
    var downlinkBytes: Int64 = 0
    var startedAt: Date?
    var lastError: String?
    var log: String = ""
    var stats: CoreStatsSnapshot = CoreStatsSnapshot()
    var resolvedIP: String?
    var failoverRequested: Bool = false

    func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    static func decode(_ data: Data) -> TunnelStatus? {
        try? JSONDecoder().decode(TunnelStatus.self, from: data)
    }
}

/// Sidecar written alongside `veil-config.json` by the app and read by the extension.
struct TunnelSession: Codable {
    var serverID: UUID?
    var serverName: String = ""
    var serverAddress: String = "127.0.0.1"
    var profileRemarks: String = ""
    var mtu: Int = 1500
    var ipv6Enabled: Bool = true
    var dnsServers: [String] = ["1.1.1.1", "8.8.8.8"]
    var excludedAddresses: [String] = []
    var excludedRanges: [String] = []
    /// JSON string passed as `options` to `rv_start` / `rv_reconfigure`.
    var optionsJSON: String = "{}"
    /// Whether `rv-ios` should emit English error strings.
    var isEnglish: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decode(T.self, forKey: key)) ?? fallback
        }
        serverID = try? c.decode(UUID.self, forKey: .serverID)
        serverName = get(.serverName, "")
        serverAddress = get(.serverAddress, "127.0.0.1")
        profileRemarks = get(.profileRemarks, "")
        mtu = get(.mtu, 1500)
        ipv6Enabled = get(.ipv6Enabled, true)
        dnsServers = get(.dnsServers, ["1.1.1.1", "8.8.8.8"])
        excludedAddresses = get(.excludedAddresses, [])
        excludedRanges = get(.excludedRanges, [])
        optionsJSON = get(.optionsJSON, "{}")
        isEnglish = get(.isEnglish, true)
    }

    /// Whether two sessions need different OS tunnel network settings.
    func sameNetwork(as other: TunnelSession) -> Bool {
        mtu == other.mtu && ipv6Enabled == other.ipv6Enabled
            && dnsServers == other.dnsServers
            && excludedAddresses == other.excludedAddresses
            && excludedRanges == other.excludedRanges
    }

    func write() throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: AppGroup.sessionURL, options: .atomic)
    }

    static func load() -> TunnelSession {
        guard let data = try? Data(contentsOf: AppGroup.sessionURL),
              let session = try? JSONDecoder().decode(TunnelSession.self, from: data) else {
            return TunnelSession()
        }
        return session
    }
}
