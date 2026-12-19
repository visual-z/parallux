import Foundation
import Observation
import ParalluxKit

/// The objects every window shares, and the one place that decides how to
/// connect (panel switch, right-click menu and overview all call here).
@MainActor @Observable
final class AppModel {
    let tunnel = TunnelController()
    let profiles = ProfileService()
    let settings = SettingsModel()
    let defaultLink = DefaultLinkMonitor()
    let links = LinkMonitor()
    let linkSettings = LinkSettingsModel()
    let linkStats = LinkStatsPoller()
    @ObservationIgnored private let notifier = LinkNotifier()
    let servers = AggregationServersModel()
    let relays = RelayLinksModel()
    let remote = RemoteControlModel()
    let routeOverrides = RouteOverrideStore()
    let groupSelections = GroupSelectionStore()
    /// A target the connections inspector asked 路由 › 试一下 to explain; consumed by RoutingView.
    var pendingExplainTarget: String?
    /// A sidebar page the panel asked the main window to show; consumed by MainWindow.
    var pendingSidebar: SidebarItem?

    /// The multipath outbound for 叠加: the chosen server over the two top links.
    func bondProvider(_ settings: LinkSettings) -> ProfileComposer.Bond? {
        guard let id = settings.bondServerID, let server = servers.servers.first(where: { $0.id == id }),
              let psk = servers.psk(for: id) else { return nil }
        return server.bond(links: enabledLinks, psk: psk)
    }

    /// "东京 VPS · 12 ms" for the panel and menu.
    var bondServerSummary: String? { servers.summary(linkSettings.value.bondServerID) }

    /// The ids on the aggregation server list, as the mode rules take them.
    private var serverIDs: [UUID] { servers.servers.map(\.id) }
    var hasAggregationServer: Bool { !servers.servers.isEmpty }
    /// 叠加 was asked for while there was no aggregation server; adding one
    /// finishes the switch. Not saved: it is something asked for in this run.
    private(set) var bondAwaitsServer = false
    /// How many mode choices were refused. The mode controls take it as their
    /// identity: a segmented control goes on showing the segment that was
    /// clicked until its view is redrawn, and a refused choice changes nothing
    /// else that would redraw it. Assumed from how the controls update, not
    /// seen in the installed app.
    private(set) var refusedModeChoices = 0
    /// Brings the main window forward; set by AppDelegate, which owns it.
    @ObservationIgnored var showMainWindow: () -> Void = {}
    var lastError: String?
    let runtime = RuntimeCoordinator()
    let workspace = WorkspaceStore()
    var applied: RuntimePlan?
    var pendingStart: RuntimePlan?
    var desiredPower: Bool?
    var probeContent: String?
    var applying = false
    var launching = true
    var firstSerial = 1
    var replay = SelectionReplay()

    var session: CoreSession { tunnel.session }

    var isOn: Bool { tunnel.isConnected || tunnel.vpnStatus == .connecting || tunnel.vpnStatus == .reasserting }

    /// Local-only controls (tunnel switch, links, mode, system proxy) are off while viewing a remote device.
    var controlsLocalCore: Bool { !remote.isRemote }

    func start() {
        // Settings saved by a build that let 叠加 be chosen without a server.
        linkSettings.value.serversChanged(serverIDs)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "ParalluxPreview") { session.loadPreview() }
        #endif
        profiles.startAutoUpdate()
        Task {
            await tunnel.load()
            await upgradeStaleExtension()
            launching = false
            if tunnel.isConnected { linkStats.start() }
            if desiredPower != nil || tunnel.isConnected { await reconcile() }
        }
        observeTunnel()
        observeProfileContent()
        observeRuntimeSettings()
        session.onGroups = { [weak self] in self?.restoreSelections() }
        observeLinkHealth()
        observeLinkSet(previous: links.links)
        linkStats.relayCarriers = { [weak self] in self?.relayCarrierTags ?? [:] }
        Task { await refreshRelayCarriers() }
    }

    /// 「自动加入新线路」: a link plugged in or pulled out while connected
    /// recomposes the profile.
    private func observeLinkSet(previous: [LinkInterface]) {
        withObservationTracking {
            _ = links.links
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let current = self.links.links
                self.observeLinkSet(previous: current)
                if self.linkSettings.value.preferences.needsRecomposition(from: previous, to: current) {
                    await self.reconcile()
                }
                // Afterwards, so the search (seconds, when an interface does
                // not answer) never delays taking a pulled link out: a relay
                // whose carrier was unplugged looks for another way to its host.
                await self.refreshRelayCarriers()
            }
        }
    }

    private func observeLinkHealth() {
        withObservationTracking {
            _ = linkStats.groups
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.notifier.update(groups: self.linkStats.groups, links: self.allLinks, enabled: self.settings.value.notifyLinkChanges)
                self.observeLinkHealth()
            }
        }
    }

    /// Starts and stops the per-link poller with the tunnel.
    private func observeTunnel() {
        withObservationTracking {
            _ = tunnel.vpnStatus
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeTunnel()
                self.statusChanged()
            }
        }
    }

    private func observeRuntimeSettings() {
        let before = settings.value
        withObservationTracking {
            _ = settings.value
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeRuntimeSettings()
                let after = self.settings.value
                if before.tunnel != after.tunnel || before.memoryLimitMB != after.memoryLimitMB ||
                    before.onDemandEnabled != after.onDemandEnabled || before.onDemandRules != after.onDemandRules {
                    await self.reconcile()
                }
            }
        }
    }

    private func observeProfileContent() {
        let key = profiles.loadKey
        withObservationTracking {
            _ = profiles.loadKey
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeProfileContent()
                guard key != self.profiles.loadKey else { return }
                if key.profile != self.profiles.loadKey.profile { self.probeContent = nil }
                await self.reconcile()
            }
        }
    }

    /// Every link the links page lists: this Mac's interfaces, then the
    /// relay links.
    var allLinks: [LinkInterface] { links.links + relays.links }

    /// Enabled links in priority order (the links page's choice). A relay
    /// link counts only while it can be used: it has its key, and its
    /// carrier is one of the enabled physical links.
    var enabledLinks: [LinkInterface] {
        let enabled = linkSettings.value.preferences.enabled(allLinks)
        let physical = enabled.filter { $0.kind != .relay }.map(\.name)
        return enabled.filter { link in
            guard link.kind == .relay, let relay = relays.relay(named: link.name) else { return link.kind != .relay }
            return relay.blocker(hasKey: relays.keyed.contains(relay.id), enabledPhysical: physical) == nil
        }
    }

    /// Why an enabled relay link is not carrying anything; nil for physical
    /// links, switched-off relays and relays in use.
    func relayBlocker(_ link: LinkInterface) -> RelayLink.Blocker? {
        guard link.kind == .relay, let relay = relays.relay(named: link.name) else { return nil }
        let physical = linkSettings.value.preferences.enabled(links.links).map(\.name)
        return relay.blocker(hasKey: relays.keyed.contains(relay.id), enabledPhysical: physical)
    }

    /// The second line of a link row: the interface for a physical link,
    /// the carrier (or what is missing) for a relay link.
    func linkDetail(_ link: LinkInterface) -> String {
        guard link.kind == .relay, let relay = relays.relay(named: link.name) else { return "\(link.displayName) · \(link.name)" }
        if relays.detecting.contains(relay.id) { return "\(link.kind.title) · 检测中..." }
        guard let carrier = relay.carrier else { return "\(link.kind.title) · 无承载线路" }
        let name = links.links.first { $0.name == carrier }.map { "\($0.kind.title)（\(carrier)）" } ?? carrier
        return "\(link.kind.title) · 经\(name)"
    }

    /// Relay link tag → carrier link tag, for the per-link rates (RelayRates).
    var relayCarrierTags: [String: String] {
        var result: [String: String] = [:]
        for link in enabledLinks where link.kind == .relay {
            if let carrier = relays.relay(named: link.name)?.carrier {
                result[ProfileComposer.linkTag(link.name)] = ProfileComposer.linkTag(carrier)
            }
        }
        return result
    }

    /// The enabled relay links as the composer takes them. Keys are read
    /// from the Keychain here and nowhere else.
    var composedRelays: [ProfileComposer.Relay] {
        enabledLinks.filter { $0.kind == .relay }.compactMap { link in
            guard let relay = relays.relay(named: link.name), let key = relays.key(for: relay.id) else { return nil }
            return relay.composed(key: key)
        }
    }

    /// Looks for relay carriers (`force`: again for every relay) and applies
    /// the result to a running tunnel.
    func refreshRelayCarriers(force: Bool = false) async {
        let snapshot = links.links
        let changed = await relays.detectCarriers(physical: snapshot, force: force)
        if changed { await reconcile() }
        // A second inventory arriving during a probe may have skipped the busy relay.
        if links.links != snapshot { Task { await refreshRelayCarriers() } }
    }

    /// Adds the relay links pasted into the links page, then finds their carriers.
    func addRelays(_ text: String) async throws {
        _ = try relays.add(text: text)
        _ = await relays.detectCarriers(physical: links.links)
        await reconcile()
    }

    func removeRelay(_ link: LinkInterface) async {
        guard let relay = relays.relay(named: link.name) else { return }
        relays.remove(relay.id)
        // Its place in the order and its switches go with it.
        linkSettings.value.preferences.order.removeAll { $0 == link.name }
        linkSettings.value.preferences.disabled.remove(link.name)
        linkSettings.value.preferences.backup.remove(link.name)
        await reconcile()
    }

    /// 聚合 / 代理 as the switches show them.
    var switches: ConnectionSwitches { ConnectionSwitches.shown(linkSettings.value.switches, running: isOn) }

    /// The links traffic actually uses: the enabled ones with 聚合 on; with it
    /// off, the one macOS routes through by default.
    var activeLinks: [LinkInterface] {
        if linkSettings.value.switches.aggregation { return enabledLinks }
        let name = defaultLink.link?.name
        return links.links.first { $0.name == name }.map { [$0] } ?? Array(enabledLinks.prefix(1))
    }

    var aggregation: AggregationPlan {
        let settings = linkSettings.value
        return AggregationPlan(settings: settings, enabled: enabledLinks,
                               hasTransport: settings.bondServerID.map(servers.keyed.contains) ?? false)
    }
    var canControlTunnel: Bool { controlsLocalCore && !tunnel.isBusy && !launching }
    var canAggregate: Bool { canControlTunnel && aggregation.available }
    var orderedLinks: [LinkInterface] { linkSettings.value.preferences.ordered(allLinks) }
    func standings(for links: [LinkInterface]) -> [String: LinkStanding] {
        let names = links.map(\.name)
        let unhealthy = Set(names.filter { linkStats.link(ProfileComposer.linkTag($0))?.healthy == false })
        return LinkStanding.all(enabled: names, backup: linkSettings.value.preferences.backup, unhealthy: unhealthy, mode: effectiveMode)
    }
    var aggregationNotice: String? { aggregation.notice }
    var effectiveMode: AggregationMode? { aggregation.effective }

    func updateLinks(_ edit: (inout LinkPreferences) -> Void) {
        edit(&linkSettings.value.preferences)
        Task { await reconcile() }
    }

    func setEnabled(_ name: String, _ enabled: Bool) {
        updateLinks { if enabled { $0.disabled.remove(name) } else { $0.disabled.insert(name) } }
    }

    /// The one way the mode changes (the panel, the overview, settings, the
    /// menu and Shortcuts all come here). 叠加 with no aggregation server is
    /// refused and the main window shows where to add one.
    @discardableResult
    func setMode(_ mode: AggregationMode) async -> LinkSettings.ModeChange {
        let change = linkSettings.value.choose(mode, servers: serverIDs)
        bondAwaitsServer = change == .needsServer
        guard change == .applied else {
            refusedModeChoices += 1
            pendingSidebar = .aggregationServer
            showMainWindow()
            return change
        }
        await reconcile()
        return change
    }

    /// Adds the server a link describes. The first one becomes the server in
    /// use, and finishes a switch to 叠加 that was waiting for it.
    @discardableResult
    func addAggregationServer(link: String) async throws -> AggregationServer {
        let server = try servers.add(link: link)
        linkSettings.value.serversChanged(serverIDs, awaitingBond: bondAwaitsServer)
        bondAwaitsServer = false
        await reconcile()
        return server
    }

    /// Removes a server. Another one takes over if it was in use; with none
    /// left, 叠加 becomes 分流 (the page asks before that happens).
    func removeAggregationServer(_ id: UUID) async {
        servers.remove(id)
        linkSettings.value.serversChanged(serverIDs)
        await reconcile()
    }

    func useAggregationServer(_ id: UUID) async {
        linkSettings.value.useServer(id, servers: serverIDs)
        await reconcile()
    }

    /// After an app update the running extension is the old build, whose Mach
    /// service this app cannot reach; replace it, and bring a tunnel that was
    /// on back up.
    private func upgradeStaleExtension() async {
        let signed = AppGroup.identifier() != nil
        guard signed, tunnel.hasConfiguration else { return }
        let status: LaunchUpgrade.Status = switch tunnel.vpnStatus {
        case .connected: .connected
        case .connecting: .connecting
        case .reasserting: .reasserting
        case .disconnecting: .disconnecting
        default: .disconnected
        }
        let stale = await tunnel.needsActivation()
        guard desiredPower != false else { return }
        switch LaunchUpgrade.action(signed: signed, status: status, stale: stale) {
        case .none:
            return
        case .replace:
            await tunnel.install()
        case .replaceAndReconnect:
            await tunnel.disconnect()
            guard await tunnel.waitUntilStopped() else { lastError = "断开超时"; return }
            await tunnel.install()
            if tunnel.phase == .ready, desiredPower == nil { desiredPower = true }
        }
    }

    /// The power button, the menu's 启动 / 停止 and URLs: start with the last
    /// combination of switches (decision 21).
    func setOn(_ on: Bool) async {
        if on { linkSettings.value.switches = ConnectionSwitches.forStart(linkSettings.value.switches) }
        desiredPower = on
        probeContent = nil
        await reconcile()
    }

    func setSwitch(_ which: ConnectionSwitches.Which, on: Bool) async {
        let (next, action) = ConnectionSwitches.toggle(linkSettings.value.switches, running: desiredPower ?? isOn, which, on: on)
        guard action != .nothing else { return }
        linkSettings.value.switches = next
        await setOn(action != .disconnect)
    }

    func connect(overrideContent: String) async {
        probeContent = overrideContent
        desiredPower = true
        await reconcile()
    }

    func select(profile id: UUID) async {
        do { try profiles.store.select(id) } catch { lastError = error.localizedDescription; return }
        probeContent = nil
        await reconcile()
    }

    private var displayedTunnel: StatusLine.Tunnel {
        switch tunnel.vpnStatus {
        case .connected: .connected
        case .connecting, .reasserting: .connecting
        case .disconnecting: .disconnecting
        default: .disconnected
        }
    }

    var statusLine: String {
        let setup: StatusLine.Setup = switch tunnel.phase {
        case .awaitingApproval: .awaitingApproval
        case let .failed(message): .failed(message)
        default: .ready
        }
        let linkText: String? = effectiveMode != nil
            ? "\(effectiveMode?.title ?? "") · \(activeLinks.count) 条线路"
            : defaultLink.link?.kind
        return StatusLine.text(setup: setup, tunnel: displayedTunnel, actionError: lastError ?? tunnel.startError ?? session.actionError,
                               coreError: session.lastError, linkKind: linkText)
    }

    var menuBarState: MenuBarIcon.State {
        let state = displayedTunnel
        let setupFailed = if case .failed = tunnel.phase { true } else { false }
        // The menu item belongs to this Mac even when the inspector follows a remote core.
        let localError = state == .connected ? controlsLocalCore && session.lastError != nil : tunnel.startError != nil
        let unhealthyLink = state == .connected && switches.aggregation && enabledLinks.contains {
            linkStats.link(ProfileComposer.linkTag($0.name))?.healthy == false
        }
        return .resolve(tunnel: state, switches: switches, effectiveMode: state == .connected ? effectiveMode : nil,
                        serviceError: setupFailed || lastError != nil || localError, linkError: unhealthyLink)
    }
}
