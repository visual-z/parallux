import Foundation
import Observation

/// SFM #97 网络质量 and #98 STUN, through a chosen outbound of the running core.
@MainActor @Observable
final class NetworkToolsRunner {
    private(set) var quality: NetworkMeasurement.Quality?
    private(set) var stun: NetworkMeasurement.STUN?
    private(set) var running: String?
    private(set) var error: String?

    /// Why 20 s: libbox's default (LibboxNetworkQualityDefaultMaxRuntimeSeconds) is in this range; a bound keeps a stuck test finite.
    nonisolated static let qualitySeconds: Int32 = 20

    func runQuality(target: CommandTarget, outbound: String) {
        guard running == nil else { return }
        running = "网络质量"
        error = nil
        NetworkMeasurement.quality(target: target, outbound: outbound, serial: false, seconds: Self.qualitySeconds) { [weak self] result, message in
            Task { @MainActor in
                self?.running = nil
                self?.quality = result
                self?.error = message
            }
        }
    }

    func runSTUN(target: CommandTarget, outbound: String) {
        guard running == nil else { return }
        running = "STUN"
        error = nil
        NetworkMeasurement.stun(target: target, outbound: outbound) { [weak self] result, message in
            Task { @MainActor in
                self?.running = nil
                self?.stun = result
                self?.error = message
            }
        }
    }
}
