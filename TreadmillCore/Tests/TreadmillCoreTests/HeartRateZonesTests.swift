import Testing
@testable import TreadmillCore

@Test func maxHeartRateIsEstimatedFromAge() {
    #expect(HeartRateZones.estimatedMaxHeartRate(age: 40) == 180)
    #expect(HeartRateZones.estimatedMaxHeartRate(age: 30) == 187)
    #expect(HeartRateZones.estimatedMaxHeartRate(age: 55) == 170)
}

@Test func withNothingEnteredTheZonesAssumeAFortyYearOld() {
    let zones = HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil)
    #expect(zones.maxHeartRate == 180)
    #expect(zones.restingHeartRate == nil)
    #expect(zones.source == .assumedAge(40))
    #expect(zones.boundaries == [90, 108, 126, 144, 162, 180])
}

@Test func anEnteredAgeChangesTheMax() {
    let zones = HeartRateZones(age: 30, maxHeartRate: nil, restingHeartRate: nil)
    #expect(zones.maxHeartRate == 187)
    #expect(zones.source == .age(30))
    #expect(zones.boundaries == [94, 112, 131, 150, 168, 187])
}

@Test func anEnteredMaxBeatsTheAge() {
    let zones = HeartRateZones(age: 30, maxHeartRate: 200, restingHeartRate: nil)
    #expect(zones.maxHeartRate == 200)
    #expect(zones.source == .enteredMax)
    #expect(zones.boundaries == [100, 120, 140, 160, 180, 200])
}

@Test func aRestingHeartRateUsesTheHeartRateReserve() {
    let zones = HeartRateZones(age: 40, maxHeartRate: nil, restingHeartRate: 60)
    #expect(zones.restingHeartRate == 60)
    // 60 + 50%, 60%, 70%, 80%, 90% and 100% of (180 − 60).
    #expect(zones.boundaries == [120, 132, 144, 156, 168, 180])
}

@Test func valuesOutsideSensibleRangesAreIgnored() {
    let zones = HeartRateZones(age: 4, maxHeartRate: 400, restingHeartRate: 5)
    #expect(zones.source == .assumedAge(40))
    #expect(zones.maxHeartRate == 180)
    #expect(zones.restingHeartRate == nil)
}

@Test func aRestingHeartRateNearTheMaxIsIgnored() {
    let zones = HeartRateZones(age: nil, maxHeartRate: 120, restingHeartRate: 115)
    #expect(zones.maxHeartRate == 120)
    #expect(zones.restingHeartRate == nil)
}

@Test func eachHeartRateFallsInOneZone() {
    let zones = HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil)
    #expect(zones.zone(for: 89) == nil)
    #expect(zones.zone(for: 90) == 1)
    #expect(zones.zone(for: 107) == 1)
    #expect(zones.zone(for: 108) == 2)
    #expect(zones.zone(for: 130) == 3)
    #expect(zones.zone(for: 150) == 4)
    #expect(zones.zone(for: 162) == 5)
    #expect(zones.zone(for: 195) == 5)
}

@Test func chartRangeRoundsOutToTensWithRoomAroundTheLine() {
    #expect(HeartRateZones.chartRange(for: [96, 104, 121]) == 90...130)
    #expect(HeartRateZones.chartRange(for: [100]) == 90...110)
    #expect(HeartRateZones.chartRange(for: []) == nil)
}

@Test func bandsAreClippedToTheChartRange() {
    let zones = HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil)
    let bands = zones.bands(in: 80...130)
    #expect(bands == [
        HeartRateZones.Band(zone: 1, lower: 90, upper: 108),
        HeartRateZones.Band(zone: 2, lower: 108, upper: 126),
        HeartRateZones.Band(zone: 3, lower: 126, upper: 130),
    ])
}

@Test func zoneFiveReachesTheTopOfTheChart() {
    let zones = HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil)
    let bands = zones.bands(in: 150...200)
    #expect(bands == [
        HeartRateZones.Band(zone: 4, lower: 150, upper: 162),
        HeartRateZones.Band(zone: 5, lower: 162, upper: 200),
    ])
    #expect(zones.bands(in: 50...80).isEmpty)
}
