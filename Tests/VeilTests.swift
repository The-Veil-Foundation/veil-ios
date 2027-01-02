import XCTest
@testable import Veil

final class VeilTests: XCTestCase {

    func testVeilCoreVersionAndSmartRules() {
        let version = VeilCoreBridge.version()
        XCTAssertFalse(version.isEmpty)
        XCTAssertNotEqual(version, "unknown")

        let rules = VeilCoreBridge.smartRulesJSON()
        XCTAssertTrue(rules.hasPrefix("[") || rules.hasPrefix("{"))
    }

    func testStatsReaderParsesRYNETST1Layout() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-veil-stats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var slots = [UInt64](repeating: 0, count: 32)
        let magicBytes = Array("RYNETST1".utf8)
        slots[0] = magicBytes.enumerated().reduce(0) { $0 | (UInt64($1.element) << (UInt64($1.offset) * 8)) }
        slots[3] = 12345 // Up
        slots[4] = 67890 // Down
        slots[5] = 4     // TcpActive
        slots[6] = 2     // UdpActive
        slots[18] = 9    // ProxyOk
        slots[19] = 1    // ProxyFail

        var data = Data()
        for value in slots {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        try data.write(to: tmp)

        let snap = StatsReader.read(from: tmp)
        XCTAssertEqual(snap.upBytes, 12345)
        XCTAssertEqual(snap.downBytes, 67890)
        XCTAssertEqual(snap.activeConnections, 6)
        XCTAssertEqual(snap.packetLossPercent, 10.0, accuracy: 0.01)
    }

    func testTrafficStatsStoreRecordsAndReturns7Days() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-traffic-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = TrafficStatsStore(fileURL: tmp)
        store.record(downDelta: 1000, upDelta: 250)
        store.record(downDelta: 500, upDelta: 250)

        let week = store.lastDays(7)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last?.downBytes, 1500)
        XCTAssertEqual(week.last?.upBytes, 500)
    }

    func testWidgetSnapshotRoundTrip() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-widget-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let favID = UUID()
        let snap = WidgetSnapshot(
            isConnected: true,
            isConnecting: false,
            isPaused: false,
            serverID: favID,
            serverName: "NL #1",
            connectedSince: nil,
            downlinkBytes: 4096,
            uplinkBytes: 1024,
            favorites: [WidgetFavorite(id: favID, name: "NL #1")]
        )
        snap.save(to: tmp)
        let loaded = WidgetSnapshot.load(from: tmp)
        XCTAssertEqual(loaded.serverName, "NL #1")
        XCTAssertTrue(loaded.isConnected)
        XCTAssertEqual(loaded.favorites.count, 1)
    }

    func testMobileProfileBuilderSupportsAllProtocols() throws {
        var hy2 = ProxyConfig(name: "HY2", proto: .hysteria2, address: "1.2.3.4", port: 443)
        hy2.password = "secret"
        XCTAssertTrue(VeilCoreProfileBuilder.supports(hy2))

        var settings = AppSettings()
        settings.tlsFragmentEnabled = true
        let json = try VeilCoreProfileBuilder.mobileProfileJSON(active: hy2, allServers: [hy2], settings: settings)
        XCTAssertTrue(json.contains("\"hysteria\""))
        XCTAssertTrue(json.contains(hy2.id.uuidString))
    }
}
