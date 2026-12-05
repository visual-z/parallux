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
        CommandTarget.set(.init(server: .init(name: "fixture", address: address), secret: ""))
        let session = CoreSession()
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
    }
}
