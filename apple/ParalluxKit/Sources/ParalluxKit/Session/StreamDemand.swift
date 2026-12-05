/// One page's independent share in an on-demand stream. Returns an edge only
/// when the consumer needs to retain or release the shared subscription.
public struct StreamDemand: Sendable {
    private var held = false
    public init() {}
    public mutating func update(mounted: Bool, visible: Bool) -> Bool? {
        let next = mounted && visible
        guard next != held else { return nil }
        held = next
        return next
    }
}
