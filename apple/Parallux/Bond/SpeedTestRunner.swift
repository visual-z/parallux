import Foundation
import Observation
import ParalluxKit

/// 单线程下载测速: one serial (single-connection) network quality test per
/// link outbound, then one through the bond, all inside the extension's core.
@MainActor @Observable
final class SpeedTestRunner {
    private(set) var results: [SpeedTest.Result] = []
    private(set) var current: String?
    private(set) var error: String?
    var isRunning: Bool { current != nil }

    /// Why 10 s: long enough for TCP to leave slow start on a few hundred Mbps,
    /// short enough to run four paths in under a minute. Assumed.
    nonisolated static let secondsPerPath: Int32 = 10

    func run(paths: [(label: String, outbound: String, isBond: Bool)]) {
        guard !isRunning else { return }
        results = []
        error = nil
        Task {
            for path in paths {
                current = path.label
                let rate = await Self.measure(target: .local, outbound: path.outbound)
                results.append(SpeedTest.Result(label: path.label, rate: rate, isBond: path.isBond))
            }
            current = nil
        }
    }

    /// Bytes per second, or nil when the test fails.
    nonisolated static func measure(target: CommandTarget, outbound: String) async -> Int64? {
        await withCheckedContinuation { continuation in
            NetworkMeasurement.quality(target: target, outbound: outbound, serial: true, seconds: secondsPerPath) { result, _ in
                // Network quality reports bits/s; SpeedTest shows bytes/s.
                continuation.resume(returning: result.map { $0.download / 8 })
            }
        }
    }
}
