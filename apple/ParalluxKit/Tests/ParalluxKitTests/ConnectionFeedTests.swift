import Foundation
import ParalluxKit
import Testing

struct ConnectionFeedTests {
    @Test func connectionDemandBalancesAcrossVisibilityAndMountChanges() {
        // Every pair of successive states of two independent consumers,
        // including a late occlusion callback after a page disappeared.
        for before in 0..<16 {
            for after in 0..<16 {
                var demand = [StreamDemand(), StreamDemand()], balances = [0, 0]
                for state in [0, before, after, after, 0] {
                    for i in demand.indices {
                        let bits = state >> (2 * i)
                        let mounted = bits & 1 != 0, visible = bits & 2 != 0
                        if let retain = demand[i].update(mounted: mounted, visible: visible) {
                            balances[i] += retain ? 1 : -1
                        }
                        #expect(balances[i] == (mounted && visible ? 1 : 0))
                    }
                }
            }
        }
    }

    @Test func theConnectionSnapshotDecodesDatesAndExactCounters() throws {
        let data = Data(#"[{"id":"a","process":"Example","destination":"example.org:443","rule":"r","outbound":"p","chain":["p","n"],"network":"udp","uplinkTotal":9007199254740993,"downlinkTotal":0,"createdAt":1234,"isClosed":true,"uplink":3,"downlink":7,"outboundType":"selector"}]"#.utf8)
        let rows = try ConnectionRow.decodeSnapshot(data)
        #expect(rows == [ConnectionRow(id: "a", process: "Example", destination: "example.org:443", rule: "r", outbound: "p", chain: ["p", "n"], network: "udp", uplinkTotal: 9_007_199_254_740_993, createdAt: Date(timeIntervalSince1970: 1.234), isClosed: true, uplink: 3, downlink: 7, outboundType: "selector")])
        #expect(try ConnectionRow.decodeSnapshot(Data("[]".utf8)).isEmpty)
    }
}
