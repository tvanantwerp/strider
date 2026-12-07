import Testing
@testable import TreadmillCore

@Test func formatsImperial() {
    #expect(UnitSystem.imperial.formatSpeed(hundredthsKmh: 400) == "2.5")
    #expect(UnitSystem.imperial.formatDistance(meters: 7870) == "4.89")
}
@Test func formatsMetric() {
    #expect(UnitSystem.metric.formatSpeed(hundredthsKmh: 400) == "4.0")
    #expect(UnitSystem.metric.formatDistance(meters: 7870) == "7.87")
}
@Test func metricStepsByPointOneKmh() {
    #expect(SpeedStepper.next(from: 400, up: true, units: .metric) == 410)
    #expect(SpeedStepper.next(from: 400, up: false, units: .metric) == 390)
}
@Test func imperialStepsByPointOneMphRoundedToTreadmillGrid() {
    #expect(SpeedStepper.next(from: 400, up: true, units: .imperial) == 420)   // 2.5 → 2.6 mph
    #expect(SpeedStepper.next(from: 400, up: false, units: .imperial) == 390)  // 2.5 → 2.4 mph
    #expect(SpeedStepper.next(from: 420, up: true, units: .imperial) == 430)   // 2.6 → 2.7 mph
    #expect(SpeedStepper.next(from: 430, up: true, units: .imperial) == 450)   // 2.7 → 2.8 mph
}
@Test func everyPressChangesTheValueUnlessAtALimit() {
    for start in stride(from: 110, through: 1190, by: 10) {
        #expect(SpeedStepper.next(from: start, up: true, units: .imperial) > start)
        #expect(SpeedStepper.next(from: start, up: false, units: .imperial) < start)
    }
}
@Test func clampsToRange() {
    #expect(SpeedStepper.next(from: 1200, up: true, units: .imperial) == 1200)
    #expect(SpeedStepper.next(from: 1190, up: true, units: .imperial) == 1200)
    #expect(SpeedStepper.next(from: 100, up: false, units: .metric) == 100)
}
@Test func mc11AcceptsOnlyWholeTenthsFromOneToTwelveKmh() {
    let range = SpeedRange.mc11
    #expect([100, 110, 400, 1190, 1200].allSatisfy(range.accepts))
    // 65_636 would truncate to 100 in the two bytes sent, so it must be refused, not wrapped.
    #expect(![-100, 0, 90, 99, 105, 401, 1201, 1210, 65_636].contains(where: range.accepts))
}
