import Foundation

public struct RuntimePlan: Equatable, Sendable {
    public enum Change { case start, restart, reload, unchanged }
    public let profile: UUID?
    public let probe: Bool
    public let options: TunnelStartOptions
    public let onDemand: Bool
    public let rules: [OnDemandRuleModel]

    public init(profile: UUID?, probe: Bool, content: String, settings: AppSettings) {
        self.profile = profile
        self.probe = probe
        options = settings.startOptions(content: content)
        onDemand = settings.onDemandEnabled
        rules = settings.onDemandRules
    }

    public func change(from old: Self?, connected: Bool) -> Change {
        guard connected else { return .start }
        guard let old else { return .reload }
        if self == old { return .unchanged }
        var previous = old.options
        previous.configContent = options.configContent
        if profile != old.profile || probe != old.probe || previous != options || onDemand != old.onDemand || rules != old.rules {
            return .restart
        }
        return .reload
    }
}

/// Coalesce to one latest input while an effect suspends. Only the worker that
/// acquired the drain runs effects; an invalidation never creates a second worker.
@MainActor public final class RuntimeCoordinator {
    private var revision = 0
    private var draining = false
    public init() {}
    public func current(_ token: Int) -> Bool { token == revision }
    public func reconcile(_ apply: (Int) async -> Void) async {
        revision += 1
        guard !draining else { return }
        draining = true
        defer { draining = false }
        while true {
            let token = revision
            await apply(token)
            if current(token) { return }
        }
    }
}
