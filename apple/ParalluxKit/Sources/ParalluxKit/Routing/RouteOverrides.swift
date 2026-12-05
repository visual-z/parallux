import Foundation

/// 「改走」: per-profile rule overrides kept in the app (decision 20). The
/// profile file is never edited; the composer rewrites a rule's outbound when
/// connecting.
///
/// An override names a rule by content, not by its position: `identity` is the
/// action plus the canonical match condition (`RouteRule.identity`), and
/// `occurrence` picks one of several rules with the same condition. A
/// subscription that reorders or inserts rules therefore keeps the override on
/// the traffic the user chose, and a rule that disappears drops the override
/// instead of hitting its neighbour. Data saved before stable identities has
/// only `ruleIndex` + `fingerprint`; `reconcile` migrates it once.
public struct RouteOverride: Codable, Equatable, Sendable {
    /// Position in the profile the override was last resolved against.
    public var ruleIndex: Int
    /// `RouteRule.condition` (sing-box's printed match key); nil identity's
    /// fallback for data saved before identities.
    public var fingerprint: String
    public var outbound: String?
    public var name: String?
    /// `RouteRule.identity` this override was made against; nil for legacy data.
    public var identity: String?
    /// Which of several rules with the same identity this override names.
    public var occurrence: Int?

    public init(ruleIndex: Int, fingerprint: String, outbound: String? = nil, name: String? = nil,
                identity: String? = nil, occurrence: Int? = nil) {
        self.ruleIndex = ruleIndex
        self.fingerprint = fingerprint
        self.outbound = outbound
        self.name = name
        self.identity = identity
        self.occurrence = occurrence
    }
}

public struct RouteOverrides: Codable, Equatable, Sendable {
    public var items: [RouteOverride] = []
    public init(items: [RouteOverride] = []) { self.items = items }

    public struct Result: Equatable, Sendable {
        public var config: String
        /// Rule indices whose outbound was rewritten.
        public var applied: Set<Int>
        /// Overrides dropped: rule moved or changed, or target outbound gone.
        public var stale: [RouteOverride]
    }

    /// What survives a new version of the profile.
    public struct Reconciliation: Equatable, Sendable {
        /// Resolved overrides, ready to save back.
        public var overrides: RouteOverrides
        /// Their rule no longer exists.
        public var dropped: [RouteOverride]
        /// Their target outbound no longer exists; the name is kept.
        public var clearedTargets: [RouteOverride]
        public init(overrides: RouteOverrides, dropped: [RouteOverride], clearedTargets: [RouteOverride]) {
            self.overrides = overrides
            self.dropped = dropped
            self.clearedTargets = clearedTargets
        }
    }

    /// Every tag an override may point at: outbounds and endpoints.
    public static func outboundTags(in config: String) -> Set<String> {
        guard let root = (try? JSONSerialization.jsonObject(with: Data(config.utf8))) as? [String: Any] else {
            return []
        }
        var tags = Set(((root["outbounds"] as? [[String: Any]]) ?? []).compactMap { $0["tag"] as? String })
        tags.formUnion(((root["endpoints"] as? [[String: Any]]) ?? []).compactMap { $0["tag"] as? String })
        return tags
    }

    /// Resolves overrides against one version of the profile and drops what no
    /// longer has a rule. A target that is gone clears only the reroute; a
    /// user-given name survives because it belongs to the traffic class.
    public static func reconcile(_ overrides: RouteOverrides, with profile: RouteProfile,
                                 outboundTags: Set<String>) -> Reconciliation {
        let resolver = RuleResolver(profile: profile)
        var kept: [RouteOverride] = []
        var dropped: [RouteOverride] = []
        var cleared: [RouteOverride] = []
        var position: [Int: Int] = [:]
        for original in overrides.items {
            guard let index = resolver.index(for: original) else {
                dropped.append(original)
                continue
            }
            let rule = profile.rules[index]
            var item = original
            item.ruleIndex = index
            item.fingerprint = rule.condition
            item.identity = rule.identity
            item.occurrence = resolver.occurrence(of: index)
            if let target = item.outbound, rule.outbound == nil || !outboundTags.contains(target) {
                item.outbound = nil
                // Report the item as saved: callers compare it with their own copy.
                cleared.append(original)
            }
            guard item.outbound != nil || !(item.name ?? "").isEmpty else { continue }
            // Two saved items for one rule (older data): the last one wins.
            if let existing = position[index] {
                kept[existing] = item
            } else {
                position[index] = kept.count
                kept.append(item)
            }
        }
        return Reconciliation(overrides: RouteOverrides(items: kept), dropped: dropped, clearedTargets: cleared)
    }

    /// Rewrites route.rules[i].outbound for every valid override.
    public static func apply(_ overrides: RouteOverrides, to config: String) -> Result {
        guard !overrides.items.isEmpty, var root = (try? JSONSerialization.jsonObject(with: Data(config.utf8))) as? [String: Any],
              var route = root["route"] as? [String: Any], var rules = route["rules"] as? [[String: Any]] else {
            return Result(config: config, applied: [], stale: [])
        }
        let profile = RouteProfile.parse(config)
        let reconciliation = reconcile(overrides, with: profile, outboundTags: outboundTags(in: config))
        var applied: Set<Int> = []
        for item in reconciliation.overrides.items {
            guard let target = item.outbound, item.ruleIndex >= 0, item.ruleIndex < rules.count else { continue }
            rules[item.ruleIndex]["outbound"] = target
            applied.insert(item.ruleIndex)
        }
        let stale = reconciliation.dropped + reconciliation.clearedTargets
        guard !applied.isEmpty else { return Result(config: config, applied: [], stale: stale) }
        route["rules"] = rules
        root["route"] = route
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            return Result(config: config, applied: [], stale: stale)
        }
        return Result(config: String(decoding: data, as: UTF8.self), applied: applied, stale: stale)
    }

    /// Valid overrides' names by rule index.
    public func names(for profile: RouteProfile) -> [Int: String] {
        let resolver = RuleResolver(profile: profile)
        var names: [Int: String] = [:]
        for item in items {
            guard let index = resolver.index(for: item), let name = item.name, !name.isEmpty else { continue }
            names[index] = name
        }
        return names
    }

    /// Indices of rules whose outbound an override changes (for the 「已覆盖」 badge).
    public func reroutedIndices(for profile: RouteProfile) -> Set<Int> {
        let resolver = RuleResolver(profile: profile)
        var indices: Set<Int> = []
        for item in items where item.outbound != nil {
            guard let index = resolver.index(for: item), profile.rules[index].outbound != nil else { continue }
            indices.insert(index)
        }
        return indices
    }

    /// The override of one rule, resolved against the current profile.
    public func override(for index: Int, in profile: RouteProfile) -> RouteOverride? {
        let resolver = RuleResolver(profile: profile)
        return items.last { resolver.index(for: $0) == index }
    }

    /// Sets or clears the override of one rule; nil outbound and nil name removes it.
    public mutating func set(rule: RouteRule, in profile: RouteProfile, outbound: String?, name: String?) {
        let resolver = RuleResolver(profile: profile)
        items.removeAll { resolver.index(for: $0) == rule.index }
        let name = name?.isEmpty == true ? nil : name
        guard outbound != nil || name != nil else { return }
        items.append(RouteOverride(ruleIndex: rule.index, fingerprint: rule.condition, outbound: outbound, name: name,
                                   identity: rule.identity, occurrence: resolver.occurrence(of: rule.index)))
    }
}

/// Resolves a saved override to a rule of this profile, preferring the saved
/// index when it still carries the same identity.
private struct RuleResolver {
    let profile: RouteProfile
    private let byIdentity: [String: [Int]]

    init(profile: RouteProfile) {
        self.profile = profile
        var byIdentity: [String: [Int]] = [:]
        for rule in profile.rules { byIdentity[rule.identity, default: []].append(rule.index) }
        self.byIdentity = byIdentity
    }

    /// How many earlier rules share this rule's identity.
    func occurrence(of index: Int) -> Int {
        guard index >= 0, index < profile.rules.count else { return 0 }
        let identity = profile.rules[index].identity
        return profile.rules[..<index].filter { $0.identity == identity }.count
    }

    func index(for item: RouteOverride) -> Int? {
        if let identity = item.identity, !identity.isEmpty, let candidates = byIdentity[identity] {
            if candidates.contains(item.ruleIndex) { return item.ruleIndex }
            if let occurrence = item.occurrence, occurrence >= 0, occurrence < candidates.count {
                return candidates[occurrence]
            }
            return nil
        }
        // Legacy data: the index is trusted only while the printed condition
        // still matches. An empty condition (logical rules, ip_is_private) is
        // not a fingerprint, so it cannot be matched safely.
        guard !item.fingerprint.isEmpty else { return nil }
        if item.ruleIndex >= 0, item.ruleIndex < profile.rules.count,
           profile.rules[item.ruleIndex].condition == item.fingerprint,
           profile.rules[item.ruleIndex].outbound != nil {
            return item.ruleIndex
        }
        let candidates = profile.rules.filter { $0.condition == item.fingerprint && $0.outbound != nil }
        return candidates.count == 1 ? candidates[0].index : nil
    }
}
