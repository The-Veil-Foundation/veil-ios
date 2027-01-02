import Foundation

/// App-side and probe-side structured log ring buffers (500 lines each) plus
/// offline `core.log` disk reader and ANSI code stripper (full parity with Android).
final class AppEventLog: @unchecked Sendable {
    static let shared = AppEventLog()

    private let lock = NSLock()
    private var appEntries: [String] = []
    private var checkEntries: [String] = []
    private let limit = 500

    var appText: String {
        lock.lock()
        defer { lock.unlock() }
        return appEntries.joined(separator: "\n")
    }

    var checksText: String {
        lock.lock()
        defer { lock.unlock() }
        return checkEntries.joined(separator: "\n")
    }

    func recordApp(_ message: String, level: AppLog.Level = .info) {
        let line = AppLog.format(level, component: .app, message)
            .trimmingCharacters(in: .newlines)
        lock.lock()
        appEntries.append(line)
        if appEntries.count > limit {
            appEntries.removeFirst(appEntries.count - limit)
        }
        lock.unlock()
    }

    func recordCheck(_ message: String, level: AppLog.Level = .info) {
        let line = AppLog.format(level, component: .network, message)
            .trimmingCharacters(in: .newlines)
        lock.lock()
        checkEntries.append(line)
        if checkEntries.count > limit {
            checkEntries.removeFirst(checkEntries.count - limit)
        }
        lock.unlock()
    }

    func clearApp() {
        lock.lock()
        appEntries.removeAll()
        lock.unlock()
    }

    func clearChecks() {
        lock.lock()
        checkEntries.removeAll()
        lock.unlock()
    }

    /// Reads the tail of `core.log` directly from the shared App Group container
    /// so tunnel logs remain inspectable even after the VPN disconnects or fails.
    static func readCoreLogTail(maxBytes: Int = 256 * 1024) -> String {
        guard let handle = try? FileHandle(forReadingFrom: AppGroup.logURL) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return "" }
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        var text = String(decoding: data, as: UTF8.self)
        if offset > 0, let nl = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: nl)...])
        }
        return text
    }

    /// Strips ANSI escape sequences (CSI / OSC) from log text.
    static func stripANSI(_ input: String) -> String {
        guard input.contains("\u{001B}") else { return input }
        return input.replacingOccurrences(
            of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
    }
}
