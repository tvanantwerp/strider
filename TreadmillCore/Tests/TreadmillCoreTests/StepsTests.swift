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
    #expect(StepReconciler.reconcile(treadmillTotal: 11773, overlapTreadmill: 11773, overlapStrap: 11760.4)
        == StepSummary(shown: 11760, treadmill: 11773, strap: 11760, disagreed: false))
}
@Test func partialOverlapFillsRestFromTreadmill() {
    #expect(StepReconciler.reconcile(treadmillTotal: 10000, overlapTreadmill: 4000, overlapStrap: 4100).shown == 10100)
}
@Test func farOffFallsBackToTreadmillAndFlags() {
    let s = StepReconciler.reconcile(treadmillTotal: 10000, overlapTreadmill: 10000, overlapStrap: 8500)
    #expect(s.shown == 10000 && s.disagreed && s.strap == 8500)
}
@Test func noStrapDataShowsTreadmillWithoutFlag() {
    #expect(StepReconciler.reconcile(treadmillTotal: 5000, overlapTreadmill: 0, overlapStrap: 0)
        == StepSummary(shown: 5000, treadmill: 5000, strap: nil, disagreed: false))
}
