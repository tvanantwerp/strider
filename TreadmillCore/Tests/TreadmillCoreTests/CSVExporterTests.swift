import Testing
import Foundation
@testable import TreadmillCore

private let start = try! Date("2026-12-04T13:14:00Z", strategy: .iso8601)

private func walk(strap: Int?, avg: Int?, max: Int?) -> WalkRow {
    walk(steps: StepSummary(shown: 11760, treadmill: 11773, strap: strap, disagreed: false), avg: avg, max: max)
}

private func walk(steps: StepSummary, avg: Int? = 96, max: Int? = 112) -> WalkRow {
    WalkRow(id: UUID(), startedAt: start, movingSeconds: 7089, distanceMeters: 7870,
            steps: steps, averageHeartRate: avg, maxHeartRate: max, kilocalories: 566)
}

@Test func walksCSVHeaderAndRow() {
    let csv = CSVExporter.walks([walk(strap: 11760, avg: 96, max: 112)], units: .imperial)
    #expect(csv == "start,moving_time_s,distance_mi,steps,treadmill_steps,strap_steps,avg_hr,max_hr,kcal\n2026-12-04T13:14:00Z,7089,4.89,11760,11773,11760,96,112,566\n")
    let metric = CSVExporter.walks([], units: .metric)
    #expect(metric == "start,moving_time_s,distance_km,steps,treadmill_steps,strap_steps,avg_hr,max_hr,kcal\n")
    let empty = CSVExporter.walks([walk(strap: nil, avg: nil, max: nil)], units: .imperial)
    #expect(empty.contains("11760,11773,,,,566\n"))
}

@Test func samplesCSVHeader() {
    let s = WalkSample(at: start, speedHundredthsKmh: 400, distanceMeters: 10, treadmillSteps: 5, heartRate: nil, cadence: 90)
    let csv = CSVExporter.samples([(walkStart: start, sample: s)])
    #expect(csv == "walk_start,time,speed_kmh,distance_m,treadmill_steps,heart_rate,cadence\n2026-12-04T13:14:00Z,2026-12-04T13:14:00Z,4.00,10,5,,90\n")
}

@Test func walksCSVLeavesStepsEmptyWhenNothingCountedThem() {
    let csv = CSVExporter.walks([walk(steps: StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))], units: .imperial)
    #expect(csv.hasSuffix("\n2026-12-04T13:14:00Z,7089,4.89,,,,96,112,566\n"))
}

@Test func walksCSVWritesOnlyTheStrapStepsWhenOnlyTheStrapCounted() {
    let csv = CSVExporter.walks([walk(steps: StepSummary(shown: 640, treadmill: nil, strap: 640, disagreed: false))], units: .imperial)
    #expect(csv.hasSuffix("\n2026-12-04T13:14:00Z,7089,4.89,640,,640,96,112,566\n"))
}

@Test func samplesCSVLeavesStepsEmptyWhenTheTreadmillDoesNotCount() {
    let s = WalkSample(at: start, speedHundredthsKmh: 400, distanceMeters: 10, treadmillSteps: nil, heartRate: 98, cadence: nil)
    let csv = CSVExporter.samples([(walkStart: start, sample: s)])
    #expect(csv.hasSuffix("\n2026-12-04T13:14:00Z,2026-12-04T13:14:00Z,4.00,10,,98,\n"))
}
