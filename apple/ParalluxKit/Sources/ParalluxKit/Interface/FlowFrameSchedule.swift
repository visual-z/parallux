/// The frame the display link needs, independent of how often SwiftUI delivers input.
public struct FlowFrameSchedule: Sendable {
    public enum Phase: Sendable { case still, traffic, easing }
    private var phase: Phase = .still

    public init() {}

    public mutating func update(sampleChanged: Bool, hasTraffic: Bool, allowsMotion: Bool, at time: Double) {
        phase = !allowsMotion ? .still : sampleChanged ? .easing : hasTraffic ? .traffic : .still
    }

    public func phase(at time: Double) -> Phase { phase }
}
