import Foundation

/// A subscription can fill in a selector's members over several updates. Once
/// resolved, never fight a later manual change on that subscription.
public struct SelectionReplay {
    private var serial = 0
    private var resolved = Set<String>()
    public init() {}

    public mutating func next(serial: Int, remembered: [String: String], groups: [OutboundGroupModel],
                              selectors: [String: Set<String>]) -> GroupSelections.Plan? {
        guard serial >= self.serial, !groups.isEmpty else { return nil }
        if serial != self.serial { resolved = []; self.serial = serial }
        var ready = [String: String]()
        let byTag = Dictionary(groups.map { ($0.tag, $0) }, uniquingKeysWith: { first, _ in first })
        for (group, node) in remembered where !resolved.contains(group) {
            if let snapshot = byTag[group], snapshot.items.isEmpty { continue }
            if selectors[group]?.contains(node) == true,
               byTag[group]?.items.contains(where: { $0.tag == node }) != true { continue }
            ready[group] = node
            resolved.insert(group)
        }
        guard !ready.isEmpty else { return nil }
        var plan = GroupSelections.plan(ready, groups: groups)
        for (group, node) in remembered where ready[group] == nil {
            plan.kept.append(.init(group: group, node: node))
        }
        plan.kept.sort { $0.group < $1.group }
        return plan
    }
}
