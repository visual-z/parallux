import Foundation
import Testing
@testable import ParalluxKit

struct RuntimeOwnershipTests {
    @Test @MainActor func aBurstDuringApplicationIsCoalescedToOneLatestEffect() async {
        for count in [0, 1, 2, 1000] {
            let coordinator = RuntimeCoordinator()
            var runs: [Int] = []
            var nested = false
            await coordinator.reconcile { token in
                runs.append(token)
                if runs.count == 1 {
                    for _ in 0..<count { await coordinator.reconcile { _ in nested = true } }
                }
            }
            #expect(!nested)
            #expect(runs == (count == 0 ? [1] : [1, count + 1]))
            #expect(coordinator.current(count + 1))
        }
    }

    @Test func failedChangesNeverDeduplicateAgainstAnAttempt() {
        let id = UUID()
        var settings = AppSettings()
        func make(_ content: String, _ profile: UUID? = nil) -> RuntimePlan {
            RuntimePlan(profile: profile ?? id, probe: false, content: content, settings: settings)
        }
        let old = make("A"), next = make("B")
        #expect(next.change(from: old, connected: false) == .start)
        #expect(next.change(from: old, connected: true) == .reload)
        #expect(next.change(from: nil, connected: true) == .reload)
        #expect(next.change(from: next, connected: true) == .unchanged)
        #expect(make("B", UUID()).change(from: next, connected: true) == .restart)
        settings.memoryLimitMB = 128
        #expect(make("B").change(from: next, connected: true) == .restart)
    }

    @Test func missingAndPartialGroupsCanCompleteOnTheSameSubscription() {
        var replay = SelectionReplay()
        let picks = ["A": "new", "B": "new"]
        func group(_ name: String, _ items: [String]) -> OutboundGroupModel {
            .init(tag: name, type: "selector", selectable: true, selected: "old",
                  items: items.map { .init(tag: $0, type: "Direct", delay: 0) })
        }
        func update(_ serial: Int, _ groups: [OutboundGroupModel]) -> GroupSelections.Plan? {
            replay.next(serial: serial, remembered: picks, groups: groups, selectors: ["A": ["new"], "B": ["new"]])
        }
        #expect(update(1, []) == nil)
        #expect(update(1, [group("A", [])]) == nil)
        #expect(update(1, [group("A", ["old"])]) == nil)
        let a = group("A", ["new"]), b = group("B", ["new"])
        let first = update(1, [a])
        #expect(first?.kept.count == 2)
        #expect(first?.activations.map(\.group) == ["A"])
        #expect(update(1, [a, b])?.activations.map(\.group) == ["B"])
        #expect(update(1, [a, b]) == nil)
        #expect(update(2, [a, b])?.activations.count == 2)
        #expect(update(1, [a, b]) == nil)
    }

    @Test func aRelayNeverOccupiesAPhysicalLeg() {
        var settings = LinkSettings()
        settings.mode = .bond
        for bits in 0..<64 {
            let links = (0..<6).map { i in LinkInterface(name: "p\(i)", kind: bits & (1 << i) == 0 ? .wifi : .relay, displayName: "") }
            let plan = AggregationPlan(settings: settings, enabled: links, hasTransport: true)
            #expect(plan.legs == Array(links.filter { $0.kind != .relay }.prefix(2)))
            #expect(plan.effective == (plan.legs.count == 2 ? .bond : .failover))
            #expect(AggregationPlan(settings: settings, enabled: links, hasTransport: false).effective == .failover)
        }
    }

    @Test func theCompilerAndRoutePageShareOneReconciliationIncludingEndpoints() throws {
        let raw = #"{"extra":{"x":42},"endpoints":[{"tag":"end"}],"outbounds":[{"type":"direct","tag":"d"}],"route":{"rules":[{"domain":"example.org","outbound":"d"}]}}"#
        let doc = try ProfileDocument(raw)
        var overrides = RouteOverrides()
        overrides.set(rule: doc.routes.rules[0], in: doc.routes, outbound: "end", name: "example")
        let workspace = ProfileWorkspace(document: doc, overrides: overrides)
        #expect(workspace.effectiveRoutes.rules.first?.outbound == "end")
        #expect(workspace.report.clearedTargets.isEmpty)
        let compiled = try workspace.compile(settings: LinkSettings(), links: [], bond: nil, relays: [])
        #expect(RouteProfile.parse(compiled).rules.last?.outbound == "end")
        #expect(compiled.contains("extra"))
        #expect(try workspace.compile(settings: LinkSettings(), links: [], bond: nil, relays: [], probe: true) == raw)
        #expect(doc.routes.rules.first?.outbound == "d")
    }
}
