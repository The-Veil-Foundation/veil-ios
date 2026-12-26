import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Shared snapshot persisted in the App Group for Home/Lock/Control Center widgets.
struct WidgetFavorite: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    var isConnected: Bool = false
    var isConnecting: Bool = false
    var isPaused: Bool = false
    var serverID: UUID?
    var serverName: String = "Veil"
    var connectedSince: Date?
    var downlinkBytes: Int64 = 0
    var uplinkBytes: Int64 = 0
    var favorites: [WidgetFavorite] = []
    var updatedAt: Date = Date()

    func save(to url: URL = AppGroup.widgetSnapshotURL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL = AppGroup.widgetSnapshotURL) -> WidgetSnapshot {
        guard let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return snap
    }
}

#if canImport(ActivityKit)
struct VeilLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var serverName: String
        var isPaused: Bool
        var startedAt: Date
        var downBytes: Int64
        var upBytes: Int64
    }

    var sessionID: String
}
#endif
