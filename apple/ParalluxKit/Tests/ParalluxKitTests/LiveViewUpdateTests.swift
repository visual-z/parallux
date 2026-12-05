import ParalluxKit
import Testing

struct LiveViewUpdateTests {
    @Test func routeSelectionIsAnOfferedNonemptyModeOrNothing() {
        let values = ["", "Rule", "custom", "CUSTOM"]
        for mask in 0..<(1 << values.count) {
            let modes = values.indices.compactMap { mask & (1 << $0) != 0 ? values[$0] : nil }
            for current in [nil, "", "Rule", "custom", "CUSTOM", "removed"] as [String?] {
                let expected = modes.first { !$0.isEmpty && $0 == current }
                #expect(RouteMode.selection(current, among: modes) == expected)
            }
        }
    }

    @Test func theDisplayLinkSettlesWithoutAnotherViewUpdate() {
        for traffic in [false, true] {
            var schedule = FlowFrameSchedule()
            schedule.update(sampleChanged: true, hasTraffic: true, allowsMotion: true, at: 0)
            schedule.update(sampleChanged: true, hasTraffic: !traffic, allowsMotion: true, at: 1)
            schedule.update(sampleChanged: true, hasTraffic: traffic, allowsMotion: true, at: 1.01)
            schedule.update(sampleChanged: false, hasTraffic: traffic, allowsMotion: true, at: 1.02)
            let end = 1.01 + FlowEase.duration
            #expect(schedule.phase(at: 1.02) == .easing)
            #expect(schedule.phase(at: end.nextDown) == .easing)
            #expect(schedule.phase(at: end) == (traffic ? .traffic : .still))
            #expect(schedule.phase(at: end + 1) == (traffic ? .traffic : .still))
        }
    }

    @Test func disablingMotionDiscardsTheOldEase() {
        var schedule = FlowFrameSchedule()
        schedule.update(sampleChanged: true, hasTraffic: false, allowsMotion: true, at: 0)
        #expect(schedule.phase(at: 0) == .still)
        schedule.update(sampleChanged: true, hasTraffic: true, allowsMotion: true, at: 1)
        #expect(schedule.phase(at: 1) == .easing)
        schedule.update(sampleChanged: true, hasTraffic: true, allowsMotion: false, at: 1.1)
        #expect(schedule.phase(at: 1.1) == .still)
        schedule.update(sampleChanged: true, hasTraffic: true, allowsMotion: true, at: 1.2)
        #expect(schedule.phase(at: 1.2) == .traffic)
    }
}
