import Foundation
import ParalluxKit

/// A single bounded slot. Reading a route page and compiling the same revision
/// share both the parsed document and the original reconciliation report.
@MainActor final class WorkspaceStore {
    private var cached: (ProfileService.LoadKey, ProfileWorkspace)?

    var selectors: [String: Set<String>] { cached?.1.document.selectors ?? [:] }

    func load(_ app: AppModel) async throws -> ProfileWorkspace {
        let key = app.profiles.loadKey
        let selected = app.profiles.store.selected
        let document: ProfileDocument
        if let cached, cached.0 == key, selected?.kind != .icloud {
            document = cached.1.document
        } else {
            var source = SampleProfile.content
            if let selected { source = try await app.profiles.content(of: selected) }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "ParalluxPreview") { source = CoreSession.previewProfile }
            #endif
            guard key == app.profiles.loadKey, !Task.isCancelled else { throw CancellationError() }
            document = try ProfileDocument(source)
        }
        let overrides = app.routeOverrides.overrides(for: key.profile)
        if let cached, cached.0 == key, cached.1.document.source == document.source,
           cached.1.report.overrides == overrides { return cached.1 }
        let workspace = ProfileWorkspace(document: document, overrides: overrides)
        cached = (key, workspace)
        if let id = key.profile, overrides != workspace.report.overrides {
            app.routeOverrides.set(workspace.report.overrides, for: id)
        }
        return workspace
    }
}
