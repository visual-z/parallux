import Foundation
import ParalluxKit
@testable import Parallux

/// Subprocess so a Swift actor trap fails one test rather than killing the test runner.
/// No AppModel, GUI, installed extension, persistent settings or real remote device.
@main struct SessionProbe {
    enum Failure: Error { case wrongAddress, snapshot, timeout(generation: Int, rows: Int, uplink: Int64?, modes: Int), selection, staleRows, retainedRows }

    @MainActor static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data("session check failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor private static func run() async throws {
        let address = CommandLine.arguments.last ?? ""
        if address == "--check-load" { return }
        guard address.hasPrefix("127.0.0.1:"), UInt16(address.dropFirst("127.0.0.1:".count)) != nil else { throw Failure.wrongAddress }
        let target = CommandTarget(remote: .init(server: .init(name: "fixture", address: address), secret: ""))
        if CommandLine.arguments.dropFirst().first == "--command-lifetime" {
            try await checkCommandLifetime(target)
            return
        }
        let session = CoreSession(target: target)
        func waitForSnapshot(_ generation: Int) async throws {
            // One UI sample per second; allow several ticks on a busy builder.
            let deadline = ContinuousClock.now + .seconds(6)
            while ContinuousClock.now < deadline {
                if session.routeMode != nil, let row = session.connections.first, row.id == "row-\(generation)", row.uplinkTotal == 74 {
                    guard session.connections.count == 1, row.downlinkTotal == 448, row.chain == ["proxy", "node"], !row.isClosed else { throw Failure.snapshot }
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Failure.timeout(generation: generation, rows: session.connections.count, uplink: session.connections.first?.uplinkTotal, modes: session.routeModes.count)
        }

        session.start()
        session.retainConnections(); session.retainConnections()
        try await waitForSnapshot(1)
        session.setRouteMode("removed")
        guard session.routeMode == "Rule" else { throw Failure.selection }
        session.setRouteMode("Custom")
        session.releaseConnections()
        guard !session.connections.isEmpty else { throw Failure.retainedRows }
        session.releaseConnections()
        guard session.connections.isEmpty else { throw Failure.staleRows }
        try await Task.sleep(for: .milliseconds(1100)) // A cancelled sampler must not refill the table.
        guard session.connections.isEmpty else { throw Failure.staleRows }
        session.retainConnections()
        try await waitForSnapshot(2)
        session.stop()
        guard session.connections.isEmpty else { throw Failure.staleRows }
        session.start()
        try await waitForSnapshot(3)
        session.releaseConnections(); session.stop()
        let previous = session.generation
        session.bind(.local)
        guard session.generation > previous, session.target.remote == nil, !session.isRunning,
              session.groups.isEmpty, session.routeModes.isEmpty, session.status == nil else { throw Failure.staleRows }
    }

    @MainActor private static func checkCommandLifetime(_ target: CommandTarget) async throws {
        enum Check: Error { case noResult, stun, quality, speed }
        // A terminal result has to be delivered to the real model, not just sent on the wire.
        func until(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(4)
            while !ready() {
                guard ContinuousClock.now < deadline else { throw Check.noResult }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let session = CoreSession(target: target)
        session.loadDeprecatedNotes()
        try await until { session.deprecatedNotes.count == 1 }
        session.closeAllConnections()
        try await until { session.actionError != nil }

        let tools = NetworkToolsRunner()
        tools.runSTUN(target: target, outbound: "fixture")
        try await until { tools.running == nil }
        guard tools.stun?.latencyMs == 19, tools.error == nil else { throw Check.stun }
        tools.runQuality(target: target, outbound: "fixture")
        try await until { tools.running == nil }
        guard tools.quality == nil, tools.error?.contains("fixture result") == true else { throw Check.quality }
        guard await SpeedTestRunner.measure(target: target, outbound: "fixture") == 80 else { throw Check.speed }

        // The server holds this final request open while checking all other connections.
        try await Task.detached {
            let checkpoint = try target.standalone()
            defer { try? checkpoint.disconnect() }
            try checkpoint.selectOutbound("checkpoint", outboundTag: "fixture")
        }.value
    }
}
