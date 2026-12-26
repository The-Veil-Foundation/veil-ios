import Foundation

/// Snapshot of the 4 KiB `RYNETST1` shared-memory stats file written by `rv-stats`.
struct CoreStatsSnapshot: Codable, Equatable, Sendable {
    var generation: UInt64 = 0
    var startedMs: UInt64 = 0
    var upBytes: UInt64 = 0
    var downBytes: UInt64 = 0
    var tcpActive: UInt64 = 0
    var udpActive: UInt64 = 0
    var tcpTotal: UInt64 = 0
    var dnsQueries: UInt64 = 0
    var errTimeout: UInt64 = 0
    var errTls: UInt64 = 0
    var errReset: UInt64 = 0
    var errRefused: UInt64 = 0
    var errOther: UInt64 = 0
    var tunDropped: UInt64 = 0
    var handshakes: UInt64 = 0
    var pings: UInt64 = 0
    var proxyConns: UInt64 = 0
    var proxyOk: UInt64 = 0
    var proxyFail: UInt64 = 0
    var keepAlive: UInt64 = 0
    var vpnUpBytes: UInt64 = 0
    var vpnDownBytes: UInt64 = 0
    var directUpBytes: UInt64 = 0
    var directDownBytes: UInt64 = 0

    var activeConnections: UInt64 { tcpActive + udpActive }
    var totalErrors: UInt64 { errTimeout + errTls + errReset + errRefused + errOther }
    var packetLossPercent: Double {
        let total = proxyOk + proxyFail
        guard total > 0 else { return 0 }
        return (Double(proxyFail) / Double(total)) * 100.0
    }
}

enum StatsReader {
    private static let magic: UInt64 = {
        let bytes: [UInt8] = Array("RYNETST1".utf8)
        return bytes.enumerated().reduce(0) { acc, item in
            acc | (UInt64(item.element) << (UInt64(item.offset) * 8))
        }
    }()

    static func read(from url: URL = AppGroup.statsURL) -> CoreStatsSnapshot {
        guard let data = try? Data(contentsOf: url), data.count >= 26 * 8 else {
            return CoreStatsSnapshot()
        }
        func slot(_ idx: Int) -> UInt64 {
            let offset = idx * 8
            var value: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &value) { dst in
                data.copyBytes(to: dst, from: offset..<(offset + 8))
            }
            return UInt64(littleEndian: value)
        }
        guard slot(0) == magic else { return CoreStatsSnapshot() }
        return CoreStatsSnapshot(
            generation: slot(1),
            startedMs: slot(2),
            upBytes: slot(3),
            downBytes: slot(4),
            tcpActive: slot(5),
            udpActive: slot(6),
            tcpTotal: slot(7),
            dnsQueries: slot(8),
            errTimeout: slot(9),
            errTls: slot(10),
            errReset: slot(11),
            errRefused: slot(12),
            errOther: slot(13),
            tunDropped: slot(14),
            handshakes: slot(15),
            pings: slot(16),
            proxyConns: slot(17),
            proxyOk: slot(18),
            proxyFail: slot(19),
            keepAlive: slot(20),
            vpnUpBytes: slot(21),
            vpnDownBytes: slot(22),
            directUpBytes: slot(23),
            directDownBytes: slot(24)
        )
    }
}
