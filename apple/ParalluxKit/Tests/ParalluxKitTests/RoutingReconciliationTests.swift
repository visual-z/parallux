import Foundation
import Testing
@testable import ParalluxKit

/// fix-profile-refresh-routing: a subscription update replaces the rules a
/// user's 「改走」 and node picks were made against. These tests pin what is
/// kept, moved, cleared and dropped when the new profile arrives.
private let reconciliationOutbounds = """
[
  {"type": "selector", "tag": "proxy", "outbounds": ["direct", "block"]},
  {"type": "selector", "tag": "流媒体", "outbounds": ["direct"]},
  {"type": "direct", "tag": "direct"},
  {"type": "block", "tag": "block"}
]
"""

private let sniffRule = #"{"action": "sniff"}"#
private let hijackRule = #"{"protocol": "dns", "action": "hijack-dns"}"#
private let privateRule = #"{"ip_is_private": true, "outbound": "direct"}"#
private let youtubeRule = #"{"rule_set": "geosite-youtube", "outbound": "流媒体"}"#
private let githubRule = #"{"domain_suffix": ["github.com"], "outbound": "proxy"}"#
private let chinaRule = #"{"rule_set": ["geosite-cn", "geoip-cn"], "outbound": "direct"}"#
private let exampleRule = #"{"domain": "example.org", "outbound": "proxy"}"#

private func reconciliationConfig(_ rules: [String]) -> String {
    #"{"outbounds": \#(reconciliationOutbounds), "route": {"rules": [\#(rules.joined(separator: ","))], "final": "proxy"}}"#
}

private func ruleOutbound(_ config: String, _ index: Int) throws -> String? {
    let root = try #require(try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
    let route = try #require(root["route"] as? [String: Any])
    let rules = try #require(route["rules"] as? [[String: Any]])
    return rules[index]["outbound"] as? String
}

private let reconciliationTags: Set<String> = ["proxy", "流媒体", "direct", "block"]

@Suite struct RouteOverrideReconciliationTests {
    private func oldProfile() -> RouteProfile {
        RouteProfile.parse(reconciliationConfig([sniffRule, hijackRule, privateRule, youtubeRule, githubRule, chinaRule]))
    }

    private func reorderedProfile() -> RouteProfile {
        RouteProfile.parse(reconciliationConfig([sniffRule, hijackRule, exampleRule, privateRule, youtubeRule, githubRule, chinaRule]))
    }

    @Test func overridesFollowTheirRuleWhenTheSubscriptionReordersRules() throws {
        let old = oldProfile()
        let moved = reorderedProfile()
        let override = RouteOverride(ruleIndex: 3, fingerprint: old.rules[3].condition, outbound: "direct", name: "YouTube",
                                     identity: old.rules[3].identity, occurrence: 0)

        let result = RouteOverrides.apply(RouteOverrides(items: [override]), to: reconciliationConfig([sniffRule, hijackRule, exampleRule, privateRule, youtubeRule, githubRule, chinaRule]))

        #expect(result.applied == [4])
        #expect(try ruleOutbound(result.config, 4) == "direct")
        #expect(try ruleOutbound(result.config, 3) == "direct", "the rule that took the old index belongs to someone else")
        #expect(try ruleOutbound(result.config, 2) == "proxy")
        #expect(moved.rules[4].condition == old.rules[3].condition)
    }

    @Test func duplicateIdenticalRulesKeepTheirOwnOverride() throws {
        let old = RouteProfile.parse(reconciliationConfig([sniffRule, hijackRule, privateRule, youtubeRule, githubRule, youtubeRule, chinaRule]))
        let new = reconciliationConfig([sniffRule, hijackRule, exampleRule, privateRule, youtubeRule, githubRule, youtubeRule, chinaRule])
        let moved = RouteProfile.parse(new)
        try #require(old.rules[3].identity == old.rules[5].identity)

        let first = RouteOverride(ruleIndex: 3, fingerprint: old.rules[3].condition, outbound: "direct",
                                  identity: old.rules[3].identity, occurrence: 0)
        let second = RouteOverride(ruleIndex: 5, fingerprint: old.rules[5].condition, outbound: "block",
                                   identity: old.rules[5].identity, occurrence: 1)
        let result = RouteOverrides.apply(RouteOverrides(items: [first, second]), to: new)

        #expect(moved.rules[4].identity == moved.rules[6].identity)
        #expect(result.applied == [4, 6])
        #expect(try ruleOutbound(result.config, 4) == "direct")
        #expect(try ruleOutbound(result.config, 6) == "block")
    }

    @Test func overridesAreDroppedOnlyWhenTheirRuleOrTargetIsGone() throws {
        let old = oldProfile()
        let item = RouteOverride(ruleIndex: 3, fingerprint: old.rules[3].condition, outbound: "gone", name: "视频",
                                 identity: old.rules[3].identity, occurrence: 0)
        let reordered = reconciliationConfig([sniffRule, hijackRule, exampleRule, privateRule, youtubeRule, githubRule, chinaRule])
        let kept = RouteOverrides.reconcile(RouteOverrides(items: [item]), with: RouteProfile.parse(reordered),
                                            outboundTags: reconciliationTags)

        #expect(kept.dropped.isEmpty)
        #expect(kept.clearedTargets.map(\.name) == ["视频"])
        let survivor = try #require(kept.overrides.items.first)
        #expect(survivor.ruleIndex == 4)
        #expect(survivor.outbound == nil)
        #expect(survivor.name == "视频")
        #expect(survivor.identity == RouteProfile.parse(reordered).rules[4].identity)
        #expect(RouteOverrides.apply(RouteOverrides(items: [item]), to: reordered).config == reordered)

        let removed = RouteProfile.parse(reconciliationConfig([sniffRule, hijackRule, privateRule, youtubeRule, githubRule]))
        let gone = RouteOverride(ruleIndex: 5, fingerprint: old.rules[5].condition, outbound: "direct",
                                 identity: old.rules[5].identity, occurrence: 0)
        let dropped = RouteOverrides.reconcile(RouteOverrides(items: [gone]), with: removed, outboundTags: reconciliationTags)
        #expect(dropped.dropped == [gone])
        #expect(dropped.overrides.items.isEmpty)
        #expect(dropped.clearedTargets.isEmpty)
    }

    @Test func logicalRulesAndEmptyFingerprintsDoNotShareOverrides() throws {
        let logicalA = #"{"type": "logical", "mode": "and", "rules": [{"domain_suffix": "a.com"}, {"network": "tcp"}], "outbound": "proxy"}"#
        let logicalB = #"{"type": "logical", "mode": "or", "rules": [{"domain_suffix": "b.com"}, {"network": "udp"}], "outbound": "direct"}"#
        let inserted = #"{"type": "logical", "mode": "and", "rules": [{"domain_suffix": "c.com"}, {"network": "tcp"}], "outbound": "proxy"}"#
        let old = RouteProfile.parse(reconciliationConfig([sniffRule, hijackRule, logicalA, logicalB, chinaRule]))
        let new = reconciliationConfig([sniffRule, hijackRule, inserted, logicalA, logicalB, chinaRule])
        let moved = RouteProfile.parse(new)
        try #require(old.rules[2].condition == "")
        try #require(old.rules[2].identity != old.rules[3].identity)
        try #require(moved.rules[2].identity != moved.rules[3].identity)

        let override = RouteOverride(ruleIndex: 2, fingerprint: "", outbound: "direct",
                                     identity: old.rules[2].identity, occurrence: 0)
        let result = RouteOverrides.apply(RouteOverrides(items: [override]), to: new)

        #expect(result.applied == [3])
        #expect(try ruleOutbound(result.config, 2) == "proxy", "the inserted logical rule is a different condition")
        #expect(try ruleOutbound(result.config, 3) == "direct")
    }

    @Test func legacyOverridesMigrateToTheNewRuleIdentity() throws {
        let old = oldProfile()
        let new = reconciliationConfig([sniffRule, hijackRule, exampleRule, privateRule, youtubeRule, githubRule, chinaRule])
        let moved = RouteProfile.parse(new)
        // Saved before stable identities: only the old index and condition.
        let legacy = RouteOverride(ruleIndex: 3, fingerprint: old.rules[3].condition, outbound: "direct", name: "YouTube")

        let reconciled = RouteOverrides.reconcile(RouteOverrides(items: [legacy]), with: moved, outboundTags: reconciliationTags)
        #expect(reconciled.dropped.isEmpty)
        let migrated = try #require(reconciled.overrides.items.first)
        #expect(migrated.ruleIndex == 4)
        #expect(migrated.identity == moved.rules[4].identity)
        #expect(migrated.occurrence == 0)
        #expect(migrated.name == "YouTube")
        let again = RouteOverrides.reconcile(reconciled.overrides, with: moved, outboundTags: reconciliationTags)
        #expect(again.overrides == reconciled.overrides, "normalized data reconciles to itself")
        #expect(again.dropped.isEmpty)
        #expect(again.clearedTargets.isEmpty)

        let result = RouteOverrides.apply(RouteOverrides(items: [legacy]), to: new)
        #expect(result.applied == [4])
        #expect(try ruleOutbound(result.config, 4) == "direct")
    }
}

@Suite struct GroupSelectionReconciliationTests {
    private func group(_ tag: String, _ type: String, selected: String, _ items: [String]) -> OutboundGroupModel {
        OutboundGroupModel(tag: tag, type: type, selectable: type == "selector", selected: selected,
                           items: items.map { .init(tag: $0, type: "trojan", delay: 0) })
    }

    private var groups: [OutboundGroupModel] {
        [group("proxy", "selector", selected: "DE-1", ["DE-1", "US-1"]),
         group("auto", "urltest", selected: "DE-1", ["DE-1", "US-1"]),
         group("流媒体", "selector", selected: "US-1", ["US-1", "US-2"])]
    }

    @Test func groupSelectionsAreRestoredOrDroppedAgainstTheNewGroups() {
        let plan = GroupSelections.plan(["proxy": "US-1", "auto": "DE-1", "lost": "US-1",
                                         "流媒体": "US-2"], groups: groups)
        #expect(plan.kept == [.init(group: "proxy", node: "US-1"), .init(group: "流媒体", node: "US-2")])
        #expect(plan.activations == [.init(group: "proxy", node: "US-1"), .init(group: "流媒体", node: "US-2")])
        #expect(plan.dropped == [.init(group: "auto", node: "DE-1"), .init(group: "lost", node: "US-1")],
                "an automatic group is never forced; a group that disappeared takes its pick with it")

        // A member that is gone is forgotten instead of being pointed at another tag.
        let missing = GroupSelections.plan(["proxy": "US-9"], groups: groups)
        #expect(missing.kept.isEmpty)
        #expect(missing.activations.isEmpty)
        #expect(missing.dropped == [.init(group: "proxy", node: "US-9")])

        // The same node name in the new profile is selected again.
        let sameName = GroupSelections.plan(["proxy": "US-1"], groups: [group("proxy", "selector", selected: "DE-1", ["US-1", "US-2"])])
        #expect(sameName.activations == [.init(group: "proxy", node: "US-1")])

        // Already the current choice: kept, but no command needed.
        let current = GroupSelections.plan(["proxy": "US-1"], groups: [group("proxy", "selector", selected: "US-1", ["DE-1", "US-1"])])
        #expect(current.kept == [.init(group: "proxy", node: "US-1")])
        #expect(current.activations.isEmpty)

        // The whole group list is gone (the new profile has no groups). The
        // app skips the empty list the core sends while an instance is not
        // started, so this path only sees a profile that really lost its groups.
        let empty = GroupSelections.plan(["proxy": "US-1"], groups: [])
        #expect(empty.kept.isEmpty)
        #expect(empty.dropped == [.init(group: "proxy", node: "US-1")])

        // A group present with no members is likewise incomplete; keep the
        // pick instead of forgetting it, but never force it.
        let incomplete = GroupSelections.plan(["proxy": "US-1"],
                                              groups: [group("proxy", "selector", selected: "", [])])
        #expect(incomplete.kept == [.init(group: "proxy", node: "US-1")])
        #expect(incomplete.activations.isEmpty)
        #expect(incomplete.dropped.isEmpty)
    }
}
