import Foundation
import ParalluxKit

extension AppModel {
    func selectNode(group: String, outbound: String) {
        guard !controlsLocalCore || (!applying && pendingStart == nil) else { return }
        guard session.groups.contains(where: { $0.tag == group && $0.selectable && $0.items.contains { $0.tag == outbound } }) else { return }
        session.select(group: group, outbound: outbound)
        if let id = localProfile { groupSelections.remember(group: group, node: outbound, for: id) }
    }

    private var localProfile: UUID? {
        guard controlsLocalCore, !applying, pendingStart == nil, probeContent == nil, tunnel.isConnected,
              linkSettings.value.switches.proxy, session.groupsSerial >= firstSerial,
              let id = profiles.store.selectedID, applied?.profile == id else { return nil }
        return id
    }

    func restoreSelections() {
        guard let id = localProfile, let plan = replay.next(serial: session.groupsSerial,
            remembered: groupSelections.selections(for: id), groups: session.groups,
            selectors: workspace.selectors) else { return }
        groupSelections.apply(plan, for: id)
        for pick in plan.activations { session.select(group: pick.group, outbound: pick.node) }
    }

    func statusChanged() {
        guard !launching else { return }
        if tunnel.isConnected {
            linkStats.start()
            if let pendingStart {
                applied = pendingStart
                self.pendingStart = nil
            }
            restoreSelections()
            Task { await reconcile() }
        } else {
            linkStats.stop()
            if tunnel.vpnStatus == .disconnected || tunnel.vpnStatus == .invalid {
                pendingStart = nil
                applied = nil
                if desiredPower == true && !applying { Task { await reconcile() } }
            }
        }
    }

    func reconcile() async {
        guard !launching else { return }
        await runtime.reconcile { token in
            do { try await self.applyDesired(token) }
            catch is CancellationError { return }
            catch {
                if self.runtime.current(token) {
                    self.lastError = "运行设置未生效：\(error.localizedDescription)"
                    self.desiredPower = nil
                }
            }
        }
    }

    private func applyDesired(_ token: Int) async throws {
        if desiredPower == false {
            desiredPower = nil
            pendingStart = nil
            await tunnel.disconnect()
            return
        }
        if tunnel.isBusy || pendingStart != nil { return }
        let key = profiles.loadKey
        let source: ProfileWorkspace
        if let probeContent {
            source = ProfileWorkspace(document: try ProfileDocument(probeContent), overrides: RouteOverrides())
        } else { source = try await workspace.load(self) }
        guard runtime.current(token), key == profiles.loadKey, desiredPower == true || tunnel.isConnected,
              pendingStart == nil else { return }
        let preferences = linkSettings.value
        let enabled = enabledLinks
        let bond = preferences.mode == .bond && preferences.switches.aggregation ? bondProvider(preferences) : nil
        let topology = AggregationPlan(settings: preferences, enabled: enabled, hasTransport: bond != nil)
        var resolved = preferences
        resolved.mode = topology.effective ?? preferences.mode
        let config = try source.compile(settings: resolved, links: enabled, bond: bond,
                                        relays: preferences.switches.aggregation ? composedRelays : [], probe: probeContent != nil)
        let plan = RuntimePlan(profile: key.profile, probe: probeContent != nil, content: config, settings: settings.value)
        let change = plan.change(from: applied, connected: tunnel.isConnected)
        guard change != .unchanged else { desiredPower = nil; lastError = nil; return }
        applying = true
        defer { applying = false; restoreSelections() }
        if change == .reload {
            firstSerial = session.groupsSerial + 1
            do { try await tunnel.reload(plan.options) }
            catch { applied = nil; throw error }
            guard tunnel.isConnected else { applied = nil; return }
            applied = plan
        } else {
            desiredPower = true
            if change == .restart || tunnel.vpnStatus == .disconnecting {
                if change == .restart { await tunnel.disconnect() }
                guard await tunnel.waitUntilStopped() else { throw ProfileService.Failure(message: "断开超时") }
            }
            guard runtime.current(token) else { return }
            let ready = await tunnel.prepare()
            guard runtime.current(token) else { return }
            guard ready else { desiredPower = nil; return }
            firstSerial = session.groupsSerial + 1
            pendingStart = plan
            await tunnel.connect(plan.options, onDemand: (plan.onDemand, plan.rules))
            if case .failed = tunnel.phase { pendingStart = nil }
        }
        if runtime.current(token) { desiredPower = nil; lastError = nil }
    }
}
