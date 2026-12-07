import Testing
@testable import TreadmillCore

@Test func clockShowsHoursMinutesAndSeconds() {
    #expect(WalkFormat.clock(seconds: 0) == "0:00:00")
    #expect(WalkFormat.clock(seconds: 42) == "0:00:42")
    #expect(WalkFormat.clock(seconds: 7089) == "1:58:09")
    #expect(WalkFormat.clock(seconds: 36_000) == "10:00:00")
}

@Test func clockNeverGoesNegative() {
    #expect(WalkFormat.clock(seconds: -5) == "0:00:00")
}

@Test func stepsUseCommasForThousands() {
    #expect(WalkFormat.steps(0) == "0")
    #expect(WalkFormat.steps(999) == "999")
    #expect(WalkFormat.steps(11_760) == "11,760")
    #expect(WalkFormat.steps(1_234_567) == "1,234,567")
}

@Test func menuBarShowsSpeedAndDistance() {
    #expect(WalkFormat.menuBar(speedHundredthsKmh: 400, distanceMeters: 7870, units: .imperial) == "2.5 mph · 4.89 mi")
    #expect(WalkFormat.menuBar(speedHundredthsKmh: 400, distanceMeters: 7870, units: .metric) == "4.0 km/h · 7.87 km")
    #expect(WalkFormat.menuBar(speedHundredthsKmh: 0, distanceMeters: 0, units: .imperial) == "0.0 mph · 0.00 mi")
}
