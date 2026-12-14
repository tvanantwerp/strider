import Foundation
import Testing
@testable import TreadmillCore

private let newYork = TimeZone(identifier: "America/New_York")!

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = newYork
    return calendar
}

private func date(_ iso: String) -> Date {
    try! Date(iso, strategy: .iso8601)
}

private func row(startedAt: String = "2026-12-04T18:14:00Z", seconds: Int = 7089, meters: Int = 7870,
                 steps: Int = 11_760, disagreed: Bool = false, heartRate: Int? = 96) -> WalkRow {
    row(steps: StepSummary(shown: steps, treadmill: steps, strap: disagreed ? 9_000 : nil, disagreed: disagreed),
        heartRate: heartRate)
}

private func row(steps: StepSummary, heartRate: Int? = 96) -> WalkRow {
    WalkRow(id: UUID(), startedAt: date("2026-12-04T18:14:00Z"), movingSeconds: 7089, distanceMeters: 7870,
            steps: steps, averageHeartRate: heartRate, maxHeartRate: heartRate, kilocalories: 0)
}

@Test func durationShowsHoursAndMinutes() {
    #expect(WalkFormat.duration(seconds: 7089) == "1 h 58 min")
    #expect(WalkFormat.duration(seconds: 2700) == "45 min")
    #expect(WalkFormat.duration(seconds: 7200) == "2 h")
    #expect(WalkFormat.duration(seconds: 59) == "0 min")
    #expect(WalkFormat.duration(seconds: -5) == "0 min")
}

@Test func timeOfDayUsesTwelveHourClock() {
    #expect(WalkFormat.timeOfDay(date("2026-12-04T18:14:00Z"), timeZone: newYork) == "1:14 PM")
    #expect(WalkFormat.timeOfDay(date("2026-12-04T15:30:00Z"), timeZone: newYork) == "10:30 AM")
}

@Test func dayNameIsTodayYesterdayOrMediumDate() {
    let now = date("2026-12-04T20:00:00Z")
    let today = calendar.startOfDay(for: now)
    let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
    let earlier = calendar.date(byAdding: .day, value: -3, to: today)!
    #expect(WalkFormat.dayName(today, now: now, calendar: calendar) == "Today")
    #expect(WalkFormat.dayName(yesterday, now: now, calendar: calendar) == "Yesterday")
    #expect(WalkFormat.dayName(earlier, now: now, calendar: calendar) == "Dec 1, 2026")
}

@Test func dayHeadingAddsTheDayTotal() {
    let now = date("2026-12-04T20:00:00Z")
    let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))!
    let section = DaySection(day: yesterday, totalDistanceMeters: 7676, walks: [])
    #expect(WalkFormat.dayHeading(section, now: now, calendar: calendar, units: .imperial) == "Yesterday · 4.77 mi total")
    #expect(WalkFormat.dayHeading(section, now: now, calendar: calendar, units: .metric) == "Yesterday · 7.68 km total")
}

@Test func walkSummaryListsTimeDurationStepsAndHeartRate() {
    #expect(WalkFormat.walkSummary(row(), timeZone: newYork) == "1:14 PM · 1 h 58 min · 11,760 steps · ♥ 96")
}

@Test func walkSummaryMarksDisagreeingStepsAndSkipsMissingHeartRate() {
    let summary = WalkFormat.walkSummary(row(disagreed: true, heartRate: nil), timeZone: newYork)
    #expect(summary == "1:14 PM · 1 h 58 min · 11,760 steps ⚠︎")
}

@Test func walkSummaryLeavesOutStepsWhenNothingCountedThem() {
    let summary = WalkFormat.walkSummary(row(steps: StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false)),
                                         timeZone: newYork)
    #expect(summary == "1:14 PM · 1 h 58 min · ♥ 96")
}

@Test func walkSummaryShowsTheStrapsStepsWhenOnlyTheStrapCounted() {
    let summary = WalkFormat.walkSummary(row(steps: StepSummary(shown: 640, treadmill: nil, strap: 640, disagreed: false)),
                                         timeZone: newYork)
    #expect(summary == "1:14 PM · 1 h 58 min · 640 steps · ♥ 96")
}

@Test func walkSummaryMarksStepsOnlyWhenThereAreTwoCountsToCompare() {
    let oneCount = StepSummary(shown: 11_760, treadmill: 11_760, strap: nil, disagreed: true)
    #expect(WalkFormat.walkSummary(row(steps: oneCount), timeZone: newYork) == "1:14 PM · 1 h 58 min · 11,760 steps · ♥ 96")
}

@Test func averageSpeedIsDistanceOverMovingTime() {
    #expect(WalkFormat.averageSpeed(distanceMeters: 7870, movingSeconds: 7089, units: .imperial) == "2.5 mph")
    #expect(WalkFormat.averageSpeed(distanceMeters: 7870, movingSeconds: 7089, units: .metric) == "4.0 km/h")
    #expect(WalkFormat.averageSpeed(distanceMeters: 0, movingSeconds: 0, units: .imperial) == "—")
}

@Test func copyTextIsJustTheDistanceNumber() {
    #expect(WalkFormat.copyText(distanceMeters: 7870, units: .imperial) == "4.89")
    #expect(WalkFormat.copyText(distanceMeters: 130, units: .imperial) == "0.08")
    #expect(WalkFormat.copyText(distanceMeters: 7870, units: .metric) == "7.87")
}

@Test func walkStartNamesTheDayAndTime() {
    let now = date("2026-12-04T20:00:00Z")
    #expect(WalkFormat.walkStart(date("2026-12-04T18:14:00Z"), now: now, calendar: calendar) == "Today · 1:14 PM")
    #expect(WalkFormat.walkStart(date("2026-12-01T15:30:00Z"), now: now, calendar: calendar) == "Dec 1, 2026 · 10:30 AM")
}
