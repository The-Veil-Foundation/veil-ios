import Foundation
import VeilCoreFFI

/// Type-safe Swift 6 wrapper around the Rust `veil-core` (`rv-ios`) C FFI.
///
/// Heavy diagnostic probes (`ping`, `speedtest`, `countries`, `services`,
/// `validate`, `routing`) run inside the main app process to stay well below
/// the 50 MB NetworkExtension Jetsam ceiling; tunnel lifecycle calls run
/// inside `PacketTunnelProvider`.
enum VeilCoreBridge {

    struct CoreError: LocalizedError, Sendable {
        let message: String
        var errorDescription: String? { message }
    }

    private final class CallbackBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private static func takeString(_ ptr: UnsafeMutablePointer<CChar>?) -> String? {
        guard let ptr else { return nil }
        defer { rv_free(ptr) }
        return String(cString: ptr)
    }

    // MARK: - Metadata & Global Settings

    static func version() -> String {
        takeString(rv_version()) ?? "unknown"
    }

    static func setQuiet(_ quiet: Bool) {
        rv_set_quiet(quiet ? 1 : 0)
    }

    static func setEnglish(_ english: Bool) {
        rv_set_english(english ? 1 : 0)
    }

    static func totalBytes(uplink: Bool) -> Int64 {
        Int64(bitPattern: rv_total(uplink ? 1 : 0))
    }

    static func flushLog() {
        rv_flush_log()
    }

    static func addHosts(_ hostsJSON: String) {
        hostsJSON.withCString { rv_add_hosts($0) }
    }

    static func tunFileDescriptor() -> Int32? {
        let fd = rv_tun_fd()
        return fd >= 0 ? fd : nil
    }

    // MARK: - Tunnel Lifecycle

    final class TunnelHandle: @unchecked Sendable {
        private var raw: UnsafeMutableRawPointer?
        private var callbackRetainer: AnyObject?

        fileprivate init(raw: UnsafeMutableRawPointer, retainer: AnyObject) {
            self.raw = raw
            self.callbackRetainer = retainer
        }

        var isActive: Bool { raw != nil }

        func networkChanged(dnsServers: [String]) {
            guard let raw else { return }
            let json = (try? JSONSerialization.data(withJSONObject: dnsServers))
                .map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            json.withCString { rv_network_changed(raw, $0) }
        }

        func reconfigure(config: String,
                         profile: String,
                         hosts: String = "{}",
                         geoDir: String,
                         options: String) throws {
            guard let raw else { throw CoreError(message: "core is not running") }
            var errPtr: UnsafeMutablePointer<CChar>?
            let ok = config.withCString { cCfg in
                profile.withCString { cProf in
                    hosts.withCString { cHosts in
                        geoDir.withCString { cGeo in
                            options.withCString { cOpts in
                                rv_reconfigure(raw, cCfg, cProf, cHosts, cGeo, cOpts, &errPtr)
                            }
                        }
                    }
                }
            }
            if ok == 0 {
                throw CoreError(message: VeilCoreBridge.takeString(errPtr) ?? "reconfigure failed")
            }
        }

        func resolveHost(_ name: String) -> String? {
            guard let raw, let resolver = rv_resolver(raw) else { return nil }
            defer { rv_resolver_free(resolver) }
            return name.withCString { VeilCoreBridge.takeString(rv_resolver_resolve(resolver, $0)) }
        }

        func stop() {
            guard let raw else { return }
            self.raw = nil
            rv_stop(raw)
            callbackRetainer = nil
        }

        deinit {
            stop()
        }
    }

    private final class TunnelCallbacks: @unchecked Sendable {
        let onExit: @Sendable (String) -> Void
        let onFailing: @Sendable () -> Void

        init(onExit: @escaping @Sendable (String) -> Void,
             onFailing: @escaping @Sendable () -> Void) {
            self.onExit = onExit
            self.onFailing = onFailing
        }
    }

    static func start(fd: Int32,
                      config: String,
                      profile: String,
                      hosts: String = "{}",
                      mtu: Int32,
                      geoDir: String,
                      options: String,
                      onExit: @escaping @Sendable (String) -> Void,
                      onFailing: @escaping @Sendable () -> Void) throws -> TunnelHandle {
        let box = TunnelCallbacks(onExit: onExit, onFailing: onFailing)
        let ctx = Unmanaged.passUnretained(box).toOpaque()
        var errPtr: UnsafeMutablePointer<CChar>?

        let exitCb: rv_exit_cb = { ctx, why in
            guard let ctx else { return }
            let callbacks = Unmanaged<TunnelCallbacks>.fromOpaque(ctx).takeUnretainedValue()
            let reason = why.map { String(cString: $0) } ?? "TUN closed"
            callbacks.onExit(reason)
        }
        let failCb: rv_failing_cb = { ctx in
            guard let ctx else { return }
            let callbacks = Unmanaged<TunnelCallbacks>.fromOpaque(ctx).takeUnretainedValue()
            callbacks.onFailing()
        }

        let handle = config.withCString { cCfg in
            profile.withCString { cProf in
                hosts.withCString { cHosts in
                    geoDir.withCString { cGeo in
                        options.withCString { cOpts in
                            rv_start_ex(fd, cCfg, cProf, cHosts, mtu, cGeo, cOpts, exitCb, failCb, ctx, &errPtr)
                        }
                    }
                }
            }
        }
        guard let handle else {
            throw CoreError(message: takeString(errPtr) ?? "veil-core start failed")
        }
        return TunnelHandle(raw: handle, retainer: box)
    }

    // MARK: - Validation, Inspection & Rules

    static func validate(config: String, geoDir: String) -> String? {
        var errPtr: UnsafeMutablePointer<CChar>?
        let ok = config.withCString { cCfg in
            geoDir.withCString { cGeo in
                rv_validate(cCfg, cGeo, &errPtr)
            }
        }
        if ok != 0 { return nil }
        return takeString(errPtr) ?? "invalid configuration"
    }

    static func routing(config: String, profile: String, options: String) -> String {
        config.withCString { cCfg in
            profile.withCString { cProf in
                options.withCString { cOpts in
                    takeString(rv_routing(cCfg, cProf, cOpts)) ?? "{}"
                }
            }
        }
    }

    static func smartRulesJSON() -> String {
        takeString(rv_smart_rules()) ?? "[]"
    }

    static func importRules(_ text: String) throws -> String {
        var errPtr: UnsafeMutablePointer<CChar>?
        let res = text.withCString { takeString(rv_import_rules($0, &errPtr)) }
        if let res { return res }
        throw CoreError(message: takeString(errPtr) ?? "failed to import rules")
    }

    static func describe(_ text: String) throws -> String {
        var errPtr: UnsafeMutablePointer<CChar>?
        let res = text.withCString { takeString(rv_describe($0, &errPtr)) }
        if let res { return res }
        throw CoreError(message: takeString(errPtr) ?? "describe failed")
    }

    // MARK: - Diagnostics & Probes (Run in Main App)

    static func pingCancel() {
        rv_ping_cancel()
    }

    /// Runs batch latency probes via `veil-core` (`mode`: 0=TCP, 1=ICMP, 2=ProxyHEAD, 3=ProxyGET).
    static func ping(config: String,
                     remarks: [String],
                     mode: Int32,
                     parallel: Int32 = 12,
                     timeoutMs: Int32 = 4000,
                     pingURL: String,
                     tune: String = "{}",
                     onResult: @escaping @Sendable (String, Int32, String?) -> Void) throws -> [String: Int] {
        let remarksData = try JSONSerialization.data(withJSONObject: remarks)
        let remarksJSON = String(decoding: remarksData, as: UTF8.self)
        let box = CallbackBox(onResult)
        let ctx = Unmanaged.passUnretained(box).toOpaque()
        var errPtr: UnsafeMutablePointer<CChar>?

        let cb: rv_ping_cb = { ctx, namePtr, ms, errPtr in
            guard let ctx, let namePtr else { return }
            let box = Unmanaged<CallbackBox<@Sendable (String, Int32, String?) -> Void>>
                .fromOpaque(ctx).takeUnretainedValue()
            let name = String(cString: namePtr)
            let err = errPtr.map { String(cString: $0) }
            box.value(name, ms, err)
        }

        let raw = config.withCString { cCfg in
            remarksJSON.withCString { cRem in
                pingURL.withCString { cURL in
                    tune.withCString { cTune in
                        takeString(rv_ping(cCfg, cRem, mode, parallel, timeoutMs, cURL, cTune, cb, ctx, &errPtr))
                    }
                }
            }
        }
        guard let raw else {
            throw CoreError(message: takeString(errPtr) ?? "ping failed")
        }
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var parsed: [String: Int] = [:]
        for (k, v) in dict {
            if let num = v as? NSNumber {
                parsed[k] = num.intValue
            }
        }
        return parsed
    }

    static func countries(config: String,
                          remarks: [String],
                          parallel: Int32 = 8,
                          timeoutMs: Int32 = 5000,
                          tune: String = "{}") throws -> [String: String] {
        let remarksData = try JSONSerialization.data(withJSONObject: remarks)
        let remarksJSON = String(decoding: remarksData, as: UTF8.self)
        var errPtr: UnsafeMutablePointer<CChar>?
        let raw = config.withCString { cCfg in
            remarksJSON.withCString { cRem in
                tune.withCString { cTune in
                    takeString(rv_countries(cCfg, cRem, parallel, timeoutMs, cTune, &errPtr))
                }
            }
        }
        guard let raw else {
            throw CoreError(message: takeString(errPtr) ?? "country detection failed")
        }
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return dict
    }

    static func services(config: String,
                         remarks: String,
                         timeoutMs: Int32 = 10000,
                         tune: String = "{}") throws -> [String: String] {
        var errPtr: UnsafeMutablePointer<CChar>?
        let raw = config.withCString { cCfg in
            remarks.withCString { cRem in
                tune.withCString { cTune in
                    takeString(rv_services(cCfg, cRem, timeoutMs, cTune, &errPtr))
                }
            }
        }
        guard let raw else {
            throw CoreError(message: takeString(errPtr) ?? "service check failed")
        }
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return dict
    }

    struct SpeedtestCallbacks: @unchecked Sendable {
        let onProgress: @Sendable (Int32, Double, Double) -> Void
        let onServer: @Sendable (String) -> Void
    }

    static func speedtestCancel() {
        rv_speedtest_cancel()
    }

    static func speedtestReset() {
        rv_speedtest_reset()
    }

    static func speedtest(config: String,
                          remarks: String,
                          tune: String = "{}",
                          onProgress: @escaping @Sendable (Int32, Double, Double) -> Void,
                          onServer: @escaping @Sendable (String) -> Void) throws -> String {
        let box = CallbackBox(SpeedtestCallbacks(onProgress: onProgress, onServer: onServer))
        let ctx = Unmanaged.passUnretained(box).toOpaque()
        var errPtr: UnsafeMutablePointer<CChar>?

        let progCb: rv_progress_cb = { ctx, phase, value, fraction in
            guard let ctx else { return }
            let b = Unmanaged<CallbackBox<SpeedtestCallbacks>>.fromOpaque(ctx).takeUnretainedValue()
            b.value.onProgress(phase, value, fraction)
        }
        let srvCb: rv_server_cb = { ctx, jsonPtr in
            guard let ctx, let jsonPtr else { return }
            let b = Unmanaged<CallbackBox<SpeedtestCallbacks>>.fromOpaque(ctx).takeUnretainedValue()
            b.value.onServer(String(cString: jsonPtr))
        }

        let raw = config.withCString { cCfg in
            remarks.withCString { cRem in
                tune.withCString { cTune in
                    takeString(rv_speedtest(cCfg, cRem, cTune, progCb, srvCb, ctx, &errPtr))
                }
            }
        }
        guard let raw else {
            throw CoreError(message: takeString(errPtr) ?? "speedtest failed")
        }
        return raw
    }

    static func bootstrapHosts(_ names: [String], mode: String) throws -> [String: [String]] {
        let data = try JSONSerialization.data(withJSONObject: names)
        let json = String(decoding: data, as: UTF8.self)
        var errPtr: UnsafeMutablePointer<CChar>?
        let raw = json.withCString { cNames in
            mode.withCString { cMode in
                takeString(rv_bootstrap_hosts(cNames, cMode, &errPtr))
            }
        }
        guard let raw else {
            throw CoreError(message: takeString(errPtr) ?? "bootstrap resolve failed")
        }
        guard let outData = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: outData) as? [String: [String]] else {
            return [:]
        }
        return dict
    }
}
