import Testing
import Foundation
@testable import TreadmillCore

@Test func oneMinuteAt49IsAbout98Steps() {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 0)
    for s in 0...60 { a.add(cadencePerMinute: 49, at: t0 + Double(s), beltMoving: true) }
    #expect(abs(a.steps - 98.0) < 0.001)
}
@Test func gapsAreCappedAtFiveSeconds() {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 0)
    a.add(cadencePerMinute: 49, at: t0, beltMoving: true)
    a.add(cadencePerMinute: 49, at: t0 + 60, beltMoving: true)
    #expect(abs(a.steps - 49.0 * 2 * 5 / 60) < 0.001)
}
@Test func nothingCountsWhileBeltStopped() {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 0)
    for s in 0...30 { a.add(cadencePerMinute: 49, at: t0 + Double(s), beltMoving: false) }
    #expect(a.steps == 0)
}
@Test func clockJumpBackwardsAddsNothingButResetsTime() {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 100)
    a.add(cadencePerMinute: 60, at: t0, beltMoving: true)
    a.add(cadencePerMinute: 60, at: t0 - 50, beltMoving: true)
    #expect(a.steps == 0)
    a.add(cadencePerMinute: 60, at: t0 - 49, beltMoving: true)
    #expect(abs(a.steps - 2.0) < 0.001)
}
@Test func disconnectDropsTheGap() {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 0)
    a.add(cadencePerMinute: 60, at: t0, beltMoving: true)
    a.strapDisconnected()
    a.add(cadencePerMinute: 60, at: t0 + 3, beltMoving: true)
    #expect(a.steps == 0)
}
@Test func accumulatorSurvivesEncodeDecode() throws {
    var a = StrapStepAccumulator(); let t0 = Date(timeIntervalSince1970: 0)
    a.add(cadencePerMinute: 60, at: t0, beltMoving: true)
    a.add(cadencePerMinute: 60, at: t0 + 2, beltMoving: true)
    let b = try JSONDecoder().decode(StrapStepAccumulator.self, from: JSONEncoder().encode(a))
    #expect(a == b)
}
@Test func strapShownWhenClose() {
    #expect(StepReconciler.reconcile(treadmillTotal: 11773, overlapTreadmill: 11773, strapSteps: 11760.4)
        == StepSummary(shown: 11760, treadmill: 11773, strap: 11760, disagreed: false))
}
@Test func partialOverlapFillsRestFromTreadmill() {
    #expect(StepReconciler.reconcile(treadmillTotal: 10000, overlapTreadmill: 4000, strapSteps: 4100).shown == 10100)
}
@Test func farOffFallsBackToTreadmillAndFlags() {
    let s = StepReconciler.reconcile(treadmillTotal: 10000, overlapTreadmill: 10000, strapSteps: 8500)
    #expect(s.shown == 10000 && s.disagreed && s.strap == 8500)
    #expect(s.showsWarning)
}
@Test func noStrapDataShowsTreadmillWithoutFlag() {
    #expect(StepReconciler.reconcile(treadmillTotal: 5000, overlapTreadmill: 0, strapSteps: 0)
        == StepSummary(shown: 5000, treadmill: 5000, strap: nil, disagreed: false))
}
@Test func strapThatNeverCountedShowsTreadmillWithoutFlag() {
    let s = StepReconciler.reconcile(treadmillTotal: 5000, overlapTreadmill: 0, strapSteps: nil)
    #expect(s == StepSummary(shown: 5000, treadmill: 5000, strap: nil, disagreed: false))
    #expect(!s.showsWarning)
}
@Test func noStepsFromEitherSourceShowsNone() {
    let s = StepReconciler.reconcile(treadmillTotal: nil, overlapTreadmill: 0, strapSteps: nil)
    #expect(s == StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))
    #expect(!s.showsWarning)
}
@Test func onlyTheStrapCountingShowsTheStrapsCount() {
    let s = StepReconciler.reconcile(treadmillTotal: nil, overlapTreadmill: 0, strapSteps: 812.6)
    #expect(s == StepSummary(shown: 813, treadmill: nil, strap: 813, disagreed: false))
    #expect(!s.showsWarning)
}
@Test func warningNeedsBothCounts() {
    #expect(StepSummary(shown: 5000, treadmill: 5000, strap: 4000, disagreed: true).showsWarning)
    #expect(!StepSummary(shown: 5000, treadmill: 5000, strap: nil, disagreed: true).showsWarning)
    #expect(!StepSummary(shown: 4000, treadmill: nil, strap: 4000, disagreed: true).showsWarning)
    #expect(!StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: true).showsWarning)
    #expect(!StepSummary(shown: 5000, treadmill: 5000, strap: 5000, disagreed: false).showsWarning)
}
@Test func savedWalkKeepsItsCountsWhenTheTreadmillCounted() {
    #expect(StepSummary(savedShown: 11760, treadmill: 11773, treadmillCounted: true, strap: 11760, disagreed: false)
        == StepSummary(shown: 11760, treadmill: 11773, strap: 11760, disagreed: false))
    #expect(StepSummary(savedShown: 0, treadmill: 0, treadmillCounted: true, strap: nil, disagreed: false)
        == StepSummary(shown: 0, treadmill: 0, strap: nil, disagreed: false))
}
@Test func savedWalkWithoutAnyStepsShowsNone() {
    #expect(StepSummary(savedShown: 0, treadmill: 0, treadmillCounted: false, strap: nil, disagreed: false)
        == StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))
}
@Test func savedWalkWithOnlyStrapStepsShowsThem() {
    #expect(StepSummary(savedShown: 640, treadmill: 0, treadmillCounted: false, strap: 640, disagreed: false)
        == StepSummary(shown: 640, treadmill: nil, strap: 640, disagreed: false))
}
@Test func olderSavedWalksCountTheTreadmillWhenItHasSteps() {
    // Walks saved before the app noted whether the treadmill counted have no answer for it.
    #expect(StepSummary(savedShown: 11760, treadmill: 11773, treadmillCounted: nil, strap: 11760, disagreed: false)
        == StepSummary(shown: 11760, treadmill: 11773, strap: 11760, disagreed: false))
    #expect(StepSummary(savedShown: 0, treadmill: 0, treadmillCounted: nil, strap: nil, disagreed: false)
        == StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))
}
@Test func liveStepsFollowTheWalkInProgress() {
    let counted = StepSummary(shown: 120, treadmill: 120, strap: nil, disagreed: false)
    let none = StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false)
    let withSteps = TreadmillReading(speedHundredthsKmh: 400, distanceMeters: 10, kilocalories: 1, elapsedSeconds: 9, steps: 12)
    let withoutSteps = TreadmillReading(speedHundredthsKmh: 400, distanceMeters: 10, kilocalories: 1, elapsedSeconds: 9, steps: nil)
    #expect(StepSummary.liveShown(walk: counted, latestReading: withoutSteps) == 120)
    #expect(StepSummary.liveShown(walk: none, latestReading: withSteps) == nil)
}
@Test func liveStepsWithNoWalkDependOnTheLatestReading() {
    let withSteps = TreadmillReading(speedHundredthsKmh: 0, distanceMeters: 0, kilocalories: 0, elapsedSeconds: 0, steps: 0)
    let withoutSteps = TreadmillReading(speedHundredthsKmh: 0, distanceMeters: 0, kilocalories: 0, elapsedSeconds: 0, steps: nil)
    #expect(StepSummary.liveShown(walk: nil, latestReading: nil) == 0)
    #expect(StepSummary.liveShown(walk: nil, latestReading: withSteps) == 0)
    #expect(StepSummary.liveShown(walk: nil, latestReading: withoutSteps) == nil)
}
