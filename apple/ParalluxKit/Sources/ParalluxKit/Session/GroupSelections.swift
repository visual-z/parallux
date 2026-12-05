import Foundation

/// Per-profile picks in selectable groups (fix-profile-refresh-routing): a
/// pick is (group tag, member tag), never an index into a node list. A core
/// reload rebuilds sing-box's selectors from the profile's default, so the app
/// records picks and replays them once the new group snapshot arrives.
///
/// The snapshot must be complete: sing-box sends every group in one command
/// client callback. A group or member that is not in it is gone, not
/// "still loading", and its pick is forgotten. A new member with the same tag
/// is the same choice, which is also how Surge, mihomo and sing-box's own
/// selector cache treat it.
public enum GroupSelections {
    /// One remembered pick: a member of a group.
    public struct Selection: Codable, Equatable, Sendable {
        public var group: String
        public var node: String
        public init(group: String, node: String) {
            self.group = group
            self.node = node
        }
    }

    /// What to keep, replay, and forget against one group snapshot.
    public struct Plan: Equatable, Sendable {
        /// Picks whose group and member still exist (sorted by group).
        public var kept: [Selection]
        /// Picks to replay into the running core, because its current choice differs.
        public var activations: [Selection]
        /// Picks to forget: the group or the member is gone, or it is not selectable.
        public var dropped: [Selection]
        public init(kept: [Selection], activations: [Selection], dropped: [Selection]) {
            self.kept = kept
            self.activations = activations
            self.dropped = dropped
        }
    }

    /// Reconciled against one non-empty, complete group snapshot; the app
    /// skips the empty list the core sends for an instance that is not started
    /// (direct profile, a double reload), so it never reaches here. The first
    /// group with a tag wins if a malformed snapshot repeats it.
    public static func plan(_ remembered: [String: String], groups: [OutboundGroupModel]) -> Plan {
        let all = remembered.sorted(by: { $0.key < $1.key }).map { Selection(group: $0.key, node: $0.value) }
        var byTag: [String: OutboundGroupModel] = [:]
        for group in groups where byTag[group.tag] == nil { byTag[group.tag] = group }
        var kept: [Selection] = []
        var activations: [Selection] = []
        var dropped: [Selection] = []
        for selection in all {
            guard let group = byTag[selection.group], group.selectable else {
                dropped.append(selection)
                continue
            }
            // A selector with no members cannot be a valid profile; treat it as
            // an incomplete snapshot, keep the pick, and do not force it.
            if group.items.isEmpty {
                kept.append(selection)
                continue
            }
            guard group.items.contains(where: { $0.tag == selection.node }) else {
                dropped.append(selection)
                continue
            }
            kept.append(selection)
            if group.selected != selection.node { activations.append(selection) }
        }
        return Plan(kept: kept, activations: activations, dropped: dropped)
    }
}
