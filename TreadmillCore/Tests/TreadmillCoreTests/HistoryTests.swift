import Testing
import Foundation
@testable import TreadmillCore

private func row(_ iso: String, meters: Int) -> WalkRow {
    WalkRow(id: UUID(), startedAt: try! Date(iso, strategy: .iso8601), movingSeconds: 60,
            distanceMeters: meters, shownSteps: 0, treadmillSteps: 0, strapSteps: nil,
            stepsDisagreed: false, averageHeartRate: nil, maxHeartRate: nil, kilocalories: 0)
}

@Test func groupsByDayNewestFirst() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let a = row("2026-12-03T08:00:00Z", meters: 1000)
    let b = row("2026-12-04T08:00:00Z", meters: 2000)
    let c = row("2026-12-04T18:00:00Z", meters: 3000)
    let sections = HistoryGrouping.byDay([a, b, c], calendar: cal)
    #expect(sections.count == 2)
    #expect(sections[0].day == cal.startOfDay(for: b.startedAt))
    #expect(sections[0].totalDistanceMeters == 5000)
    #expect(sections[0].walks == [c, b])
    #expect(sections[1].totalDistanceMeters == 1000)
}

@Test func rowsAreFinishedWalksUnlessMarkedInProgress() {
    #expect(!row("2026-12-04T08:00:00Z", meters: 1000).isInProgress)
}
