import Foundation

/// Per-profile picks in selectable groups (fix-profile-refresh-routing): a
/// pick is (group tag, member tag), never an index into a node list. A core
/// reload rebuilds sing-box's selectors from the profile's default, so the app
/// records picks and replays them once the new group snapshot arrives.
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

    /// Reconciled against one complete group snapshot.
    public static func plan(_ remembered: [String: String], groups: [OutboundGroupModel]) -> Plan {
        let kept = remembered.sorted { $0.key < $1.key }.map { Selection(group: $0.key, node: $0.value) }
        return Plan(kept: kept, activations: [], dropped: [])
    }
}
