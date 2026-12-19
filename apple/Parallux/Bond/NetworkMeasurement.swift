import Foundation
import Libbox

/// STUN, quality and per-path speed tests are finite *streams*. Returning from
/// libbox's start method means subscribed, not finished. Only its terminal
/// callback (or a synchronous start error) returns the one-shot transport.
enum NetworkMeasurement {
    struct Quality: Equatable, Sendable {
        var download: Int64 // bits per second
        var upload: Int64
        var downloadRPM: Int32
        var uploadRPM: Int32
        var idleLatencyMs: Int32
    }

    struct STUN: Equatable, Sendable {
        var externalAddress: String
        var latencyMs: Int32
        var mapping: String
        var filtering: String
    }

    typealias Callback<T: Sendable> = @Sendable (T?, String?) -> Void

    static func quality(target: CommandTarget, outbound: String, serial: Bool, seconds: Int32, then: @escaping Callback<Quality>) {
        start(target, then) { client, reply in
            _ = try client.startNetworkQualityTest(LibboxNetworkQualityDefaultConfigURL, outboundTag: outbound,
                                                   serial: serial, maxRuntimeSeconds: seconds, http3: false,
                                                   handler: QualityHandler(reply))
        }
    }

    static func stun(target: CommandTarget, outbound: String, then: @escaping Callback<STUN>) {
        start(target, then) { client, reply in
            _ = try client.startSTUNTest(LibboxSTUNDefaultServer, outboundTag: outbound, handler: STUNHandler(reply))
        }
    }

    /// Go keeps the session and its handler alive in the receive goroutine.
    /// The handler owns the reply until it delivers its final value; neither a
    /// Swift handle deinit nor the Go garbage collector is a connection close.
    private static func start<T: Sendable>(_ target: CommandTarget, _ then: @escaping Callback<T>,
                                          using subscribe: @escaping @Sendable (LibboxCommandClient, Reply<T>) throws -> Void) {
        Task.detached {
            do {
                let client = try target.standalone()
                let reply = Reply<T> { value, message in
                    try? client.disconnect()
                    then(value, message)
                }
                do { try subscribe(client, reply) }
                catch { reply(nil, error.localizedDescription) }
            } catch { then(nil, error.localizedDescription) }
        }
    }

    /// Clear the callback before invoking it: close the client and notify the
    /// consumer exactly once. Never call back into Go while holding the lock.
    private final class Reply<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var done: ((T?, String?) -> Void)?

        init(_ done: @escaping (T?, String?) -> Void) { self.done = done }

        func callAsFunction(_ value: T?, _ message: String?) {
            let callback = lock.withLock { let callback = done; done = nil; return callback }
            callback?(value, message)
        }
    }

    private final class QualityHandler: NSObject, LibboxNetworkQualityTestHandlerProtocol {
        let reply: Reply<Quality>
        init(_ reply: Reply<Quality>) { self.reply = reply }
        func onError(_ message: String?) { reply(nil, message ?? "失败") }
        func onProgress(_: LibboxNetworkQualityProgress?) {}
        func onResult(_ result: LibboxNetworkQualityResult?) {
            guard let result else { return reply(nil, "没有结果") }
            reply(Quality(download: result.downloadCapacity, upload: result.uploadCapacity, downloadRPM: result.downloadRPM,
                          uploadRPM: result.uploadRPM, idleLatencyMs: result.idleLatencyMs), nil)
        }
    }

    private final class STUNHandler: NSObject, LibboxSTUNTestHandlerProtocol {
        let reply: Reply<STUN>
        init(_ reply: Reply<STUN>) { self.reply = reply }
        func onError(_ message: String?) { reply(nil, message ?? "失败") }
        func onProgress(_: LibboxSTUNTestProgress?) {}
        func onResult(_ result: LibboxSTUNTestResult?) {
            guard let result else { return reply(nil, "没有结果") }
            reply(STUN(externalAddress: result.externalAddr, latencyMs: result.latencyMs,
                       mapping: result.natTypeSupported ? LibboxFormatNATMapping(result.natMapping) : "不支持",
                       filtering: result.natTypeSupported ? LibboxFormatNATFiltering(result.natFiltering) : "不支持"), nil)
        }
    }
}
