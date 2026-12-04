import Testing
import Foundation
@testable import TreadmillCore

private let start = try! Date("2026-12-04T13:14:00Z", strategy: .iso8601)

private func walk(strap: Int?, avg: Int?, max: Int?) -> WalkRow {
    WalkRow(id: UUID(), startedAt: start, movingSeconds: 7089, distanceMeters: 7870,
            shownSteps: 11760, treadmillSteps: 11773, strapSteps: strap, stepsDisagreed: false,
            averageHeartRate: avg, maxHeartRate: max, kilocalories: 566)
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
