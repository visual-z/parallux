import Foundation

/// Keep unknown sing-box fields opaque. No Foundation object leaves the document's executor.
public struct ProfileDocument {
    public let source: String
    public let routes: RouteProfile
    public let tags: [String]
    public let selectors: [String: Set<String>]
    fileprivate let root: [String: Any]

    public init(_ source: String) throws {
        guard let root = try JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any] else {
            throw ProfileComposer.Failure.notJSON
        }
        self.root = root
        self.source = source
        routes = RouteProfile.parse(root: root)
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        tags = (outbounds + endpoints).compactMap { $0["tag"] as? String }
        var groups: [String: Set<String>] = [:]
        for item in outbounds where item["type"] as? String == "selector" {
            if let tag = item["tag"] as? String, let members = item["outbounds"] as? [String] {
                groups[tag] = Set(members)
            }
        }
        selectors = groups
    }
}

public struct ProfileWorkspace {
    public let document: ProfileDocument
    public let report: RouteOverrides.Reconciliation
    public let effectiveRoutes: RouteProfile
    let applied: Set<Int>
    private let root: [String: Any]

    public init(document: ProfileDocument, overrides: RouteOverrides) {
        self.document = document
        report = RouteOverrides.reconcile(overrides, with: document.routes, outboundTags: Set(document.tags))
        var root = document.root
        var changed = Set<Int>()
        if var route = root["route"] as? [String: Any], var rules = route["rules"] as? [[String: Any]] {
            for item in report.overrides.items {
                guard let tag = item.outbound, rules.indices.contains(item.ruleIndex) else { continue }
                rules[item.ruleIndex]["outbound"] = tag
                changed.insert(item.ruleIndex)
            }
            route["rules"] = rules
            root["route"] = route
        }
        applied = changed
        self.root = root
        effectiveRoutes = changed.isEmpty ? document.routes : RouteProfile.parse(root: root)
    }

    func encoded() throws -> String {
        try Self.encode(root)
    }

    private static func encode(_ root: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// One transformation pipeline. Probe input never inherits user redirects or modes.
    public func compile(settings: LinkSettings, links: [LinkInterface], bond: ProfileComposer.Bond?,
                        relays: [ProfileComposer.Relay], probe: Bool = false) throws -> String {
        let proxy = settings.switches.proxy
        var output = probe ? document.root : proxy ? root : DirectProfile.directRoot(document.root)
        let modes = !probe && proxy && RouteModes.insert(into: &output)
        let aggregated = settings.switches.aggregation && ProfileComposer.insert(into: &output, links: links,
            backup: settings.preferences.backup, mode: settings.mode, bond: bond, relays: relays)
        if !modes && !aggregated && (probe || (proxy && applied.isEmpty)) { return document.source }
        return try Self.encode(output)
    }
}
