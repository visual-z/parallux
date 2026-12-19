import Foundation

public struct AggregationPlan: Equatable, Sendable {
    public let effective: AggregationMode?
    public let legs: [LinkInterface]
    public let notice: String?
    public let available: Bool

    /// Two physical paths: the current multipath transport's leg count (PLAN 17, 24).
    public static func legs(in links: [LinkInterface]) -> [LinkInterface] {
        Array(links.lazy.filter { $0.kind != .relay }.prefix(2))
    }

    public init(settings: LinkSettings, enabled: [LinkInterface], hasTransport: Bool) {
        available = enabled.count >= 2
        legs = Self.legs(in: enabled)
        if !settings.switches.aggregation || !available { effective = nil }
        else if settings.mode == .bond && (!hasTransport || legs.count < 2) { effective = .failover }
        else { effective = settings.mode }
        notice = AggregationNotice.text(chosen: settings.mode, effective: effective, physicalLinks: legs.count)
    }
}
