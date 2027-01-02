import Foundation

/// Writes the Veil Core profile JSON and session sidecar into the shared App Group container.
enum TunnelConfigWriter {

    @discardableResult
    static func write(configJSON: String, session: TunnelSession) throws -> String {
        try Data(configJSON.utf8).write(
            to: AppGroup.configURL,
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        try session.write()
        return configJSON
    }

    static func loadConfig() throws -> String {
        let data = try Data(contentsOf: AppGroup.configURL)
        return String(decoding: data, as: UTF8.self)
    }
}
