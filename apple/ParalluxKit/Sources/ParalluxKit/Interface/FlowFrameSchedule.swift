/// Which frame to draw on the display link's monotonic clock. A new sample
/// between ticks supersedes the old one; there is no queued callback to cancel.
public struct FlowFrameSchedule: Sendable {
    public enum Phase: Equatable, Sendable { case still, traffic, easing }
    private var allowsMotion = false
    private var steady: Phase = .still
    private var easeEnds: Double?

    public init() {}

    public mutating func update(sampleChanged: Bool, hasTraffic: Bool, allowsMotion: Bool, at time: Double) {
        if !allowsMotion {
            easeEnds = nil
        } else if self.allowsMotion && sampleChanged {
            // Ease only between visible samples, not from a hidden or nonexistent frame.
            easeEnds = time + FlowEase.duration
        }
        self.allowsMotion = allowsMotion
        steady = allowsMotion && hasTraffic ? .traffic : .still
    }

    public func phase(at time: Double) -> Phase {
        if let easeEnds, time < easeEnds { return .easing }
        return steady
    }
}
