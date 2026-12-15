import Testing
import Foundation
@testable import TreadmillCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func reading(speed: Int, dist: Int, el: Int, steps: Int? = 0, kcal: Int = 0) -> TreadmillReading {
    TreadmillReading(speedHundredthsKmh: speed, distanceMeters: dist, kilocalories: kcal, elapsedSeconds: el, steps: steps)
}

private func endedCount(_ events: [WalkEvent]) -> Int {
    events.filter { if case .ended = $0 { true } else { false } }.count
}

/// A tracker that is partway through a walk: one reading at `t0`.
private func activeTracker() -> WalkTracker {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900), at: t0)
    return tracker
}

@Test func joinsMidWalkWithTrueTotals() {
    var tracker = WalkTracker()
    let events = tracker.ingest(
        TreadmillReading(speedHundredthsKmh: 400, distanceMeters: 7840, kilocalories: 564, elapsedSeconds: 7060, steps: 11725),
        at: t0
    )
    let sample = WalkSample(at: t0, speedHundredthsKmh: 400, distanceMeters: 7840, treadmillSteps: 11725, heartRate: nil, cadence: nil)
    #expect(events == [.started(at: t0 - 7060), .sample(sample)])
    #expect(tracker.totals?.distanceMeters == 7840)
    #expect(tracker.totals?.movingSeconds == 7060)
    #expect(tracker.totals?.kilocalories == 564)
    #expect(tracker.totals?.steps.treadmill == 11725)
    #expect(tracker.isActive)
    #expect(tracker.isBeltMoving)
}

@Test func idleTreadmillDoesNotStartWalk() {
    var tracker = WalkTracker()
    #expect(tracker.ingest(reading(speed: 0, dist: 0, el: 0), at: t0) == [])
    #expect(tracker.isActive == false)
    #expect(tracker.totals == nil)
    #expect(tracker.isBeltMoving == false)
}

@Test func counterDropWhileConnectedEndsTheWalk() {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 1500, kcal: 70), at: t0)
    // One lower reading could be a bad packet. A second in a row means the treadmill really started over.
    #expect(tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0, kcal: 0), at: t0 + 1) == [])
    #expect(tracker.isActive)
    let dropped = tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0, kcal: 0), at: t0 + 2)
    #expect(dropped.count == 1)
    if case .ended(let old)? = dropped.first {
        #expect(old.distanceMeters == 1000)
        #expect(old.movingSeconds == 600)
        #expect(old.kilocalories == 70)
        #expect(old.steps.treadmill == 1500)
    } else {
        Issue.record("the walk should have ended")
    }
    #expect(tracker.isActive == false)
    let next = tracker.ingest(reading(speed: 400, dist: 200, el: 120, steps: 300, kcal: 14), at: t0 + 60)
    #expect(next.first == .started(at: t0 + 60 - 120))
    #expect(tracker.totals?.distanceMeters == 200)
    #expect(tracker.totals?.movingSeconds == 120)
    #expect(tracker.totals?.kilocalories == 14)
    #expect(tracker.totals?.steps.treadmill == 300)
}

@Test func shortDisconnectKeepsWalk() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(tracker.tick(now: t0 + 1 + 119) == [])
    let events = tracker.ingest(reading(speed: 400, dist: 1100, el: 700), at: t0 + 125)
    #expect(endedCount(events) == 0)
    #expect(tracker.totals?.distanceMeters == 1100)
    #expect(tracker.isActive)
}

@Test func twoMinutesUnreachableEndsWalk() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    let events = tracker.tick(now: t0 + 1 + 120)
    #expect(events.count == 1)
    #expect(endedCount(events) == 1)
    #expect(tracker.isActive == false)
    #expect(tracker.totals == nil)
    #expect(tracker.tick(now: t0 + 1 + 500) == [])
}

@Test func sleepTimeDoesNotCountTowardTimeout() {
    var tracker = activeTracker()
    let t = t0 + 1
    tracker.treadmillDisconnected(at: t)
    tracker.macWillSleep(at: t + 10)
    tracker.macDidWake(at: t + 3610)
    #expect(tracker.tick(now: t + 3610 + 109) == [])
    #expect(endedCount(tracker.tick(now: t + 3610 + 110)) == 1)
}

@Test func repeatedDisconnectDoesNotRestartTimeout() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.treadmillDisconnected(at: t0 + 100)
    #expect(endedCount(tracker.tick(now: t0 + 121)) == 1)
}

@Test func tickWhileConnectedDoesNothing() {
    var tracker = activeTracker()
    tracker.macWillSleep(at: t0 + 10)
    tracker.macDidWake(at: t0 + 1000)
    #expect(tracker.tick(now: t0 + 5000) == [])
    #expect(tracker.isActive)
}

@Test func reconnectWithLowerCountersStartsNewWalk() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    let events = tracker.ingest(reading(speed: 300, dist: 50, el: 30), at: t0 + 60)
    #expect(events.count == 3)
    guard events.count == 3 else { return }
    if case .ended(let old) = events[0] {
        #expect(old.distanceMeters == 1000)
        #expect(old.startedAt == t0 - 600)
    } else {
        Issue.record("first event should be ended")
    }
    #expect(events[1] == .started(at: t0 + 60 - 30))
    if case .sample = events[2] {} else { Issue.record("third event should be a sample") }
    #expect(tracker.totals?.distanceMeters == 50)
    #expect(tracker.totals?.startedAt == t0 + 30)
}

@Test func reconnectSameSessionContinuesWalk() {
    var tracker = activeTracker()
    let startedAt = tracker.totals?.startedAt
    tracker.treadmillDisconnected(at: t0 + 1)
    let events = tracker.ingest(reading(speed: 400, dist: 1300, el: 900), at: t0 + 300)
    #expect(endedCount(events) == 0)
    #expect(tracker.totals?.startedAt == startedAt)
    #expect(tracker.totals?.movingSeconds == 900)
}

@Test func stateRoundTripsThroughCodable() throws {
    var original = activeTracker()
    original.ingestHeartRate(110, at: t0 + 0.5)
    original.ingestCadence(50, at: t0 + 0.5)
    _ = original.ingest(reading(speed: 400, dist: 1001, el: 601, steps: 902), at: t0 + 1)
    let data = try JSONEncoder().encode(original.state)
    var restored = WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: data))
    #expect(restored.state == original.state)
    let next = reading(speed: 400, dist: 1003, el: 602, steps: 904)
    #expect(original.ingest(next, at: t0 + 2) == restored.ingest(next, at: t0 + 2))
    #expect(original.totals == restored.totals)
    #expect(restored.totals != nil)
}

@Test func restoredTrackerTreatsLowerCountersAsNewWalk() throws {
    let saved = activeTracker()
    let data = try JSONEncoder().encode(saved.state)
    var restored = WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: data))
    let now = t0 + 4000
    restored.restoredAfterRelaunch(at: now)
    let events = restored.ingest(reading(speed: 400, dist: 20, el: 15), at: now + 5)
    #expect(events.count == 3)
    guard events.count == 3 else { return }
    if case .ended = events[0] {} else { Issue.record("first event should be ended") }
    #expect(events[1] == .started(at: now + 5 - 15))
    if case .sample = events[2] {} else { Issue.record("third event should be a sample") }
}

@Test func heartRateCountsOnlyWhileMoving() {
    var tracker = WalkTracker()
    tracker.ingestHeartRate(100, at: t0)
    _ = tracker.ingest(reading(speed: 400, dist: 100, el: 60), at: t0)
    tracker.ingestHeartRate(100, at: t0 + 1)
    _ = tracker.ingest(reading(speed: 400, dist: 101, el: 61), at: t0 + 1)
    tracker.ingestHeartRate(150, at: t0 + 2)
    let paused = tracker.ingest(reading(speed: 0, dist: 101, el: 61), at: t0 + 2)
    #expect(tracker.totals?.averageHeartRate == 100)
    #expect(tracker.totals?.maxHeartRate == 100)
    if case .sample(let s) = paused.last {
        #expect(s.heartRate == 150)
    } else {
        Issue.record("expected a sample")
    }
}

@Test func staleHeartRateIsLeftOutOfSamples() {
    var tracker = WalkTracker()
    tracker.ingestHeartRate(100, at: t0)
    tracker.ingestCadence(50, at: t0)
    let events = tracker.ingest(reading(speed: 400, dist: 100, el: 60), at: t0 + 6)
    if case .sample(let s) = events.last {
        #expect(s.heartRate == nil)
        #expect(s.cadence == nil)
    } else {
        Issue.record("expected a sample")
    }
    #expect(tracker.totals?.averageHeartRate == nil)
}

@Test func strapStepsUseOverlapOnly() {
    var tracker = WalkTracker()
    // First stretch: 600 s with no strap, treadmill steps 0 -> 1000.
    for s in 0...600 {
        _ = tracker.ingest(reading(speed: 400, dist: s, el: s, steps: s * 1000 / 600), at: t0 + Double(s))
    }
    #expect(tracker.totals?.steps.treadmill == 1000)
    // Second stretch: 612 s with cadence 49 (about 98 steps a minute), treadmill steps 1000 -> 2000.
    for i in 1...612 {
        let at = t0 + Double(600 + i)
        tracker.ingestCadence(49, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 600 + i, el: 600 + i, steps: 1000 + i * 1000 / 612), at: at)
    }
    let steps = tracker.totals?.steps
    #expect(steps?.treadmill == 2000)
    // The strap saw only the second stretch, so it should be close to 1000, not 2000.
    #expect(abs((steps?.strap ?? 0) - 1000) <= 5)
    #expect(abs((steps?.shown ?? 0) - 2000) <= 5)
    #expect(steps?.disagreed == false)
}

@Test func firstReadingAfterReconnectAddsNoOverlap() {
    var tracker = WalkTracker()
    // 30 s at 2 steps a second. The strap's first reading only records its time, so it counts 58 to the treadmill's 60.
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    #expect(tracker.totals?.steps.strap == 58)
    #expect(tracker.totals?.steps.shown == 1058)
    tracker.treadmillDisconnected(at: t0 + 30.5)
    tracker.ingestCadence(60, at: t0 + 32)
    // The treadmill's counter jumped by 500 steps the strap never saw.
    _ = tracker.ingest(reading(speed: 400, dist: 400, el: 400, steps: 1560), at: t0 + 32)
    let steps = tracker.totals?.steps
    #expect(steps?.treadmill == 1560)
    #expect(steps?.disagreed == false)
    #expect(steps?.strap == 58)
    #expect(steps?.shown == 1558)
}

@Test func noStrapCreditWhileTreadmillDisconnected() {
    var tracker = WalkTracker()
    for s in 0...10 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    #expect(tracker.totals?.steps.strap == 18)
    tracker.treadmillDisconnected(at: t0 + 10.5)
    for s in 11...60 { tracker.ingestCadence(60, at: t0 + Double(s)) }
    #expect(tracker.totals?.steps.strap == 18)
}

@Test func cadenceBeforeWalkIsNotCounted() {
    var tracker = WalkTracker()
    for s in 0...30 { tracker.ingestCadence(60, at: t0 + Double(s)) }
    _ = tracker.ingest(reading(speed: 400, dist: 10, el: 10, steps: 20), at: t0 + 31)
    for s in 32...40 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: s, el: s, steps: 20 + 2 * (s - 31)), at: at)
    }
    // Only cadence from 33 s to 40 s counts: 8 intervals of 2 steps.
    #expect(tracker.totals?.steps.strap == 16)
}

@Test func strapDisconnectStopsOverlap() {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    tracker.strapDisconnected(at: t0 + 30.5)
    for s in 31...40 {
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: t0 + Double(s))
    }
    let steps = tracker.totals?.steps
    #expect(steps?.treadmill == 1080)
    #expect(steps?.strap == 58)
    #expect(steps?.shown == 1078)
    #expect(steps?.disagreed == false)
}

@Test func endedTrackerKeepsNoLeftovers() {
    var tracker = WalkTracker()
    for s in 0...10 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        tracker.ingestHeartRate(120, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    tracker.treadmillDisconnected(at: t0 + 11)
    #expect(endedCount(tracker.tick(now: t0 + 131)) == 1)
    #expect(tracker.isActive == false)
    #expect(tracker.totals == nil)
    // A new walk starts from scratch: no old stretches, overlap or heart rate.
    _ = tracker.ingest(reading(speed: 400, dist: 5, el: 5, steps: 8), at: t0 + 200)
    #expect(tracker.totals?.distanceMeters == 5)
    #expect(tracker.totals?.steps == StepSummary(shown: 8, treadmill: 8, strap: nil, disagreed: false))
    #expect(tracker.totals?.averageHeartRate == nil)
}

private func saveAndRestore(_ tracker: WalkTracker) throws -> WalkTracker {
    WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: JSONEncoder().encode(tracker.state)))
}

@Test func disconnectTimingSurvivesCodable() throws {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.macWillSleep(at: t0 + 61)
    var restored = try saveAndRestore(tracker)
    restored.restoredAfterRelaunch(at: t0 + 5000)
    // 60 awake seconds were counted before the sleep, so 60 more end the walk.
    #expect(restored.tick(now: t0 + 5059) == [])
    #expect(endedCount(restored.tick(now: t0 + 5060)) == 1)
}

@Test func stateSavedWhileAsleepTimesOutAfterRestore() throws {
    var tracker = activeTracker()
    tracker.macWillSleep(at: t0 + 10)
    var restored = try saveAndRestore(tracker)
    let t = t0 + 9000
    restored.restoredAfterRelaunch(at: t)
    #expect(restored.tick(now: t + 119) == [])
    #expect(endedCount(restored.tick(now: t + 120)) == 1)
}

@Test func timeBeforeRelaunchDoesNotCountTowardTimeout() throws {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(tracker.tick(now: t0 + 2) == [])
    var restored = try saveAndRestore(tracker)
    let restoreAt = t0 + 2 + 3600
    restored.restoredAfterRelaunch(at: restoreAt)
    #expect(restored.tick(now: restoreAt + 1) == [])
    #expect(restored.tick(now: restoreAt + 118) == [])
    // 1 s was counted before the save, so the timeout lands 119 s after the restore.
    #expect(endedCount(restored.tick(now: restoreAt + 119)) == 1)
}

@Test func restoreForgetsStrapAndBeltSpeed() throws {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    var restored = try saveAndRestore(tracker)
    restored.restoredAfterRelaunch(at: t0 + 32)
    #expect(restored.isBeltMoving == false)
    _ = restored.ingest(reading(speed: 400, dist: 133, el: 133, steps: 1066), at: t0 + 33)
    #expect(restored.isBeltMoving)
    // The strap's last reading time (30 s) was forgotten, so this cadence only records its time.
    restored.ingestCadence(60, at: t0 + 34)
    #expect(restored.totals?.steps.strap == 58)
}

@Test func walkAfterTimeoutCountsOnlyTheNewPart() {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900, kcal: 50), at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(endedCount(tracker.tick(now: t0 + 121)) == 1)
    let events = tracker.ingest(reading(speed: 400, dist: 1150, el: 700, steps: 1100, kcal: 58), at: t0 + 500)
    #expect(events.first == .started(at: t0 + 500 - 100))
    if case .sample(let s) = events.last {
        #expect(s.distanceMeters == 150)
        #expect(s.treadmillSteps == 200)
    } else {
        Issue.record("expected a sample")
    }
    #expect(tracker.totals?.distanceMeters == 150)
    #expect(tracker.totals?.movingSeconds == 100)
    #expect(tracker.totals?.kilocalories == 8)
    #expect(tracker.totals?.steps.treadmill == 200)
    #expect(tracker.totals?.startedAt == t0 + 400)
    // A later counter drop ends the new walk with only the new part.
    _ = tracker.ingest(reading(speed: 400, dist: 1160, el: 701, steps: 1102, kcal: 58), at: t0 + 501)
    _ = tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0), at: t0 + 502)
    let dropped = tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0), at: t0 + 503)
    if case .ended(let totals)? = dropped.first {
        #expect(totals.distanceMeters == 160)
        #expect(totals.movingSeconds == 101)
        #expect(totals.steps.treadmill == 202)
        #expect(totals.kilocalories == 8)
    } else {
        Issue.record("the walk should have ended")
    }
    _ = tracker.ingest(reading(speed: 400, dist: 40, el: 30, steps: 50, kcal: 2), at: t0 + 600)
    #expect(tracker.totals?.distanceMeters == 40)
    #expect(tracker.totals?.movingSeconds == 30)
}

@Test func walkAfterTimeoutWithLowerCountersStartsFresh() {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900, kcal: 50), at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(endedCount(tracker.tick(now: t0 + 121)) == 1)
    let events = tracker.ingest(reading(speed: 400, dist: 50, el: 30, steps: 60, kcal: 3), at: t0 + 500)
    #expect(events.first == .started(at: t0 + 470))
    #expect(tracker.totals?.distanceMeters == 50)
    #expect(tracker.totals?.movingSeconds == 30)
    #expect(tracker.totals?.steps.treadmill == 60)
    #expect(tracker.totals?.kilocalories == 3)
}

@Test func pausedSameSessionAfterTimeoutStartsNothing() {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900), at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    _ = tracker.tick(now: t0 + 121)
    #expect(tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 300) == [])
    #expect(tracker.isActive == false)
    _ = tracker.ingest(reading(speed: 400, dist: 1010, el: 606, steps: 915), at: t0 + 306)
    #expect(tracker.totals?.distanceMeters == 10)
}

@Test func beltIsNotMovingAfterDisconnectOrTimeout() {
    var tracker = activeTracker()
    #expect(tracker.isBeltMoving)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(tracker.isBeltMoving == false)
    _ = tracker.ingest(reading(speed: 400, dist: 1010, el: 606), at: t0 + 5)
    #expect(tracker.isBeltMoving)
    tracker.treadmillDisconnected(at: t0 + 6)
    tracker.treadmillDisconnected(at: t0 + 7)
    #expect(tracker.isBeltMoving == false)
    _ = tracker.tick(now: t0 + 126)
    #expect(tracker.isActive == false)
    #expect(tracker.isBeltMoving == false)
}

// MARK: Stops, resets and long breaks while the treadmill stays connected

@Test func stopEndsTheWalkOnceTheBeltIsStill() {
    var tracker = activeTracker()
    #expect(tracker.treadmillStopped(at: t0 + 1) == [])
    #expect(tracker.isActive)
    // The belt takes a few seconds to slow down. Those readings still count.
    let slowing = tracker.ingest(reading(speed: 200, dist: 1003, el: 601, steps: 903), at: t0 + 2)
    #expect(endedCount(slowing) == 0)
    let still = tracker.ingest(reading(speed: 0, dist: 1005, el: 602, steps: 905), at: t0 + 3)
    #expect(still.count == 1)
    if case .ended(let totals)? = still.first {
        #expect(totals.distanceMeters == 1005)
        #expect(totals.movingSeconds == 602)
        #expect(totals.startedAt == t0 - 600)
    } else {
        Issue.record("the walk should have ended")
    }
    #expect(tracker.isActive == false)
    // A treadmill that stays on keeps sending the same counters with the belt still.
    #expect(tracker.ingest(reading(speed: 0, dist: 1005, el: 602, steps: 905), at: t0 + 4) == [])
    #expect(tracker.isActive == false)
}

@Test func stopWhileTheBeltIsStillEndsTheWalkAtOnce() {
    var tracker = activeTracker()
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 5)
    let events = tracker.treadmillStopped(at: t0 + 6)
    #expect(events.count == 1)
    #expect(endedCount(events) == 1)
    #expect(tracker.isActive == false)
}

@Test func stopEndsTheWalk15SecondsLaterIfTheBeltNeverShowsStill() {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 300, dist: 1002, el: 601, steps: 902), at: t0 + 2)
    #expect(tracker.tick(now: t0 + 15) == [])
    let events = tracker.tick(now: t0 + 16)
    #expect(events.count == 1)
    if case .ended(let totals)? = events.first {
        #expect(totals.distanceMeters == 1002)
    } else {
        Issue.record("the walk should have ended")
    }
    #expect(tracker.isActive == false)
}

@Test func repeatedStopMessagesDoNotPutOffTheEnd() {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.treadmillStopped(at: t0 + 10)
    #expect(endedCount(tracker.tick(now: t0 + 16)) == 1)
}

@Test func beltSlowingAfterAStopDoesNotStartAnotherWalk() {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    // This treadmill clears its counters the moment it stops, while the belt is still slowing.
    let cleared = tracker.ingest(reading(speed: 300, dist: 0, el: 0, steps: 0), at: t0 + 2)
    #expect(cleared.count == 1)
    if case .ended(let totals)? = cleared.first {
        #expect(totals.distanceMeters == 1000)
    } else {
        Issue.record("the walk should have ended")
    }
    #expect(tracker.ingest(reading(speed: 100, dist: 0, el: 0, steps: 0), at: t0 + 3) == [])
    #expect(tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0), at: t0 + 4) == [])
    #expect(tracker.isActive == false)
    // Starting the belt again later is a new walk.
    let next = tracker.ingest(reading(speed: 400, dist: 5, el: 3, steps: 6), at: t0 + 100)
    #expect(next.first == .started(at: t0 + 97))
    #expect(tracker.totals?.distanceMeters == 5)
}

@Test func walkAfterAStopCountsOnlyTheNewPart() {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2)
    #expect(tracker.isActive == false)
    // This treadmill's counters carry on when the belt starts again.
    let events = tracker.ingest(reading(speed: 400, dist: 1020, el: 615, steps: 930), at: t0 + 300)
    #expect(events.first == .started(at: t0 + 300 - 15))
    #expect(tracker.totals?.distanceMeters == 20)
    #expect(tracker.totals?.movingSeconds == 15)
    #expect(tracker.totals?.steps.treadmill == 30)
}

@Test func stopStateIsClearedOnceTheStopIsOver() {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2)
    #expect(tracker.state.stopRequestedAt == nil)

    var timedOut = activeTracker()
    _ = timedOut.treadmillStopped(at: t0 + 1)
    _ = timedOut.tick(now: t0 + 16)
    #expect(timedOut.state.stopRequestedAt == nil)
    // A new walk can start straight away after the stop is over.
    let events = timedOut.ingest(reading(speed: 400, dist: 1010, el: 606, steps: 910), at: t0 + 20)
    #expect(events.first == .started(at: t0 + 14))
}

@Test func pauseOfAnyLengthKeepsTheWalk() {
    var tracker = activeTracker()
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 5)
    // The MC11 sends nothing at all while paused.
    #expect(tracker.tick(now: t0 + 10 * 3600) == [])
    #expect(tracker.isActive)
    let events = tracker.ingest(reading(speed: 160, dist: 1000, el: 601, steps: 901), at: t0 + 10 * 3600 + 1)
    #expect(endedCount(events) == 0)
    #expect(tracker.totals?.movingSeconds == 601)
    #expect(tracker.totals?.startedAt == t0 - 600)
}

@Test func silentTreadmillAfterConnectingKeepsItsWalk() throws {
    // When the app connects to a paused MC11, it hears nothing until the belt moves again.
    var restored = try saveAndRestore(activeTracker())
    let relaunch = t0 + 5000
    restored.restoredAfterRelaunch(at: relaunch)
    restored.treadmillConnected(at: relaunch + 5)
    #expect(restored.tick(now: relaunch + 5 + 120) == [])
    #expect(restored.tick(now: relaunch + 10 * 3600) == [])
    #expect(restored.isActive)
    #expect(restored.isBeltMoving == false)
}

@Test func reconnectingStopsTheDisconnectTimeout() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.treadmillConnected(at: t0 + 100)
    tracker.macWillSleep(at: t0 + 200)
    tracker.macDidWake(at: t0 + 300)
    #expect(tracker.tick(now: t0 + 10 * 3600) == [])
    #expect(tracker.isActive)
    // A new disconnect counts its 2 minutes from zero.
    tracker.treadmillDisconnected(at: t0 + 40_000)
    #expect(tracker.tick(now: t0 + 40_119) == [])
    #expect(endedCount(tracker.tick(now: t0 + 40_120)) == 1)
}

@Test func lowerCountersRightAfterReconnectingEndTheWalkAtOnce() {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.treadmillConnected(at: t0 + 60)
    let events = tracker.ingest(reading(speed: 300, dist: 50, el: 30), at: t0 + 61)
    #expect(events.count == 3)
    #expect(endedCount(events) == 1)
    #expect(events.dropFirst().first == .started(at: t0 + 31))
}

@Test func oneOddReadingWithLowerCountersIsIgnored() {
    var tracker = activeTracker()
    // A garbled or partial packet: the parser fills the fields it didn't get with 0.
    #expect(tracker.ingest(reading(speed: 400, dist: 0, el: 0, steps: 0), at: t0 + 1) == [])
    #expect(tracker.isActive)
    let events = tracker.ingest(reading(speed: 400, dist: 1002, el: 602, steps: 903), at: t0 + 2)
    #expect(endedCount(events) == 0)
    #expect(tracker.totals?.distanceMeters == 1002)
    #expect(tracker.totals?.startedAt == t0 - 600)
    // The odd reading is forgotten, so a later one on its own is ignored too.
    #expect(tracker.ingest(reading(speed: 400, dist: 0, el: 0, steps: 0), at: t0 + 3) == [])
    #expect(tracker.isActive)
}

@Test func walkAfterAStopCountsOnlyTheNewPartAfterARelaunch() throws {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2)
    #expect(tracker.isActive == false)
    var restored = try saveAndRestore(tracker)
    restored.restoredAfterRelaunch(at: t0 + 1000)
    restored.treadmillConnected(at: t0 + 1001)
    let events = restored.ingest(reading(speed: 400, dist: 1020, el: 615, steps: 930), at: t0 + 1002)
    #expect(events.first == .started(at: t0 + 1002 - 15))
    #expect(restored.totals?.distanceMeters == 20)
}

@Test func sameSessionWithSlightlyLowerCaloriesOrStepsStillCountsOnlyTheNewPart() {
    var tracker = WalkTracker()
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900, kcal: 50), at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(endedCount(tracker.tick(now: t0 + 121)) == 1)
    // Distance and time carry on, but calories and steps read 1 lower than before.
    let events = tracker.ingest(reading(speed: 400, dist: 1010, el: 606, steps: 899, kcal: 49), at: t0 + 200)
    #expect(events.first == .started(at: t0 + 194))
    #expect(tracker.totals?.distanceMeters == 10)
    #expect(tracker.totals?.movingSeconds == 6)
    #expect(tracker.totals?.kilocalories == 0)
    #expect(tracker.totals?.steps.treadmill == 0)
    _ = tracker.ingest(reading(speed: 400, dist: 1020, el: 612, steps: 915, kcal: 51), at: t0 + 206)
    #expect(tracker.totals?.kilocalories == 2)
    #expect(tracker.totals?.steps.treadmill == 16)
}

@Test func stopStateSurvivesCodable() throws {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    var restored = try saveAndRestore(tracker)
    #expect(restored.state == tracker.state)
    #expect(endedCount(restored.tick(now: t0 + 16)) == 1)
}

@Test func savedStateFromBeforeThisChangeStillLoads() throws {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 400, dist: 0, el: 0), at: t0 + 2)
    tracker.treadmillDisconnected(at: t0 + 3)
    tracker.treadmillConnected(at: t0 + 4)
    var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(tracker.state)) as? [String: Any])
    for key in ["stopRequestedAt", "pendingCounterDrop", "noReadingSinceDisconnect", "carryOver", "treadmillID"] {
        json.removeValue(forKey: key)
    }
    // The name the previous version gave where a timed-out walk left off.
    json["timedOutCounters"] = ["distanceMeters": 10, "elapsedSeconds": 5, "kilocalories": 1, "steps": 12]
    let older = try JSONSerialization.data(withJSONObject: json)
    let restored = WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: older))
    #expect(restored.totals == tracker.totals)
}

// MARK: Where the last walk left off

private let treadmillA = UUID(uuidString: "5CD1D151-08EE-4E17-B5C8-F16B94E5E814")!
private let treadmillB = UUID(uuidString: "4BB93413-5642-4E20-9C2B-D0A4906B653B")!

/// A tracker whose walk on `treadmill` ended after 2 minutes disconnected, at `t0 + 121`,
/// with the treadmill last heard at `t0`, at 2,000 m and 30 minutes.
private func trackerAfterTimeout(on treadmill: UUID?) -> WalkTracker {
    var tracker = WalkTracker()
    tracker.treadmillConnected(id: treadmill, at: t0 - 1)
    _ = tracker.ingest(reading(speed: 400, dist: 2000, el: 1800, steps: 3000, kcal: 120), at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(endedCount(tracker.tick(now: t0 + 121)) == 1)
    return tracker
}

@Test func sameTreadmillWithinAnHourCountsOnlyTheNewPart() {
    var tracker = trackerAfterTimeout(on: treadmillA)
    tracker.treadmillConnected(id: treadmillA, at: t0 + 3599)
    _ = tracker.ingest(reading(speed: 400, dist: 2100, el: 1860, steps: 3150, kcal: 126), at: t0 + 3600)
    #expect(tracker.totals?.distanceMeters == 100)
    #expect(tracker.totals?.movingSeconds == 60)
}

@Test func countersFromMoreThanAnHourAgoAreNotUsed() {
    var tracker = trackerAfterTimeout(on: treadmillA)
    // The hour counts from the last reading, not from when the walk ended 2 minutes later.
    tracker.treadmillConnected(id: treadmillA, at: t0 + 3600)
    _ = tracker.ingest(reading(speed: 400, dist: 2100, el: 1860, steps: 3150, kcal: 126), at: t0 + 3601)
    #expect(tracker.totals?.distanceMeters == 2100)
    #expect(tracker.totals?.movingSeconds == 1860)
}

/// A tracker whose walk ended at `t0 + 2`, when the belt came to rest after a stop, with the
/// treadmill keeping its counters at 1,000 m and 10 minutes.
private func trackerAfterStop() -> WalkTracker {
    var tracker = activeTracker()
    _ = tracker.treadmillStopped(at: t0 + 1)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2)
    #expect(tracker.isActive == false)
    return tracker
}

@Test func readingsFromTheSameSessionKeepWhereTheLastWalkLeftOff() {
    var tracker = trackerAfterStop()
    // The treadmill stays connected for two hours, sending a reading with the belt still every minute.
    for minute in 1...120 {
        _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2 + TimeInterval(minute * 60))
    }
    _ = tracker.ingest(reading(speed: 400, dist: 1020, el: 615, steps: 930), at: t0 + 2 + 7201)
    #expect(tracker.totals?.distanceMeters == 20)
    #expect(tracker.totals?.movingSeconds == 15)
}

@Test func whereTheLastWalkLeftOffChangesOnlyEveryFewMinutes() {
    var tracker = trackerAfterStop()
    let ended = tracker.carryOver
    #expect(ended?.lastHeardAt == t0 + 2)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 3)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2 + 299)
    #expect(tracker.carryOver == ended)
    _ = tracker.ingest(reading(speed: 0, dist: 1000, el: 600, steps: 900), at: t0 + 2 + 300)
    #expect(tracker.carryOver?.lastHeardAt == t0 + 2 + 300)
    #expect(tracker.carryOver?.counters == ended?.counters)
}

@Test func countersFromAnotherTreadmillAreNotUsed() {
    var tracker = trackerAfterTimeout(on: treadmillA)
    tracker.treadmillConnected(id: treadmillB, at: t0 + 200)
    _ = tracker.ingest(reading(speed: 400, dist: 2100, el: 1860, steps: 3150, kcal: 126), at: t0 + 201)
    #expect(tracker.totals?.distanceMeters == 2100)
    #expect(tracker.totals?.movingSeconds == 1860)
}

@Test func yesterdaysWalkDoesNotShrinkTodaysWalk() throws {
    // Yesterday's walk ended at 2,000 m and 30 minutes when the MC11 was switched off.
    var restored = try saveAndRestore(trackerAfterTimeout(on: treadmillA))
    // Today the MC11 starts from zero, but the app first hears it 40 minutes in, at 2,700 m.
    let today = t0 + 24 * 3600
    restored.restoredAfterRelaunch(at: today)
    restored.treadmillConnected(id: treadmillA, at: today + 1)
    let events = restored.ingest(reading(speed: 400, dist: 2700, el: 2400, steps: 4000, kcal: 160), at: today + 2)
    #expect(events.first == .started(at: today + 2 - 2400))
    #expect(restored.totals?.distanceMeters == 2700)
    #expect(restored.totals?.movingSeconds == 2400)
    #expect(restored.totals?.steps.treadmill == 4000)
}

@Test func whereTheLastWalkLeftOffCanBeHandedToAFreshTracker() {
    let ended = trackerAfterTimeout(on: treadmillA)
    #expect(ended.carryOver != nil)
    var fresh = WalkTracker()
    fresh.carryOver = ended.carryOver
    fresh.treadmillConnected(id: treadmillA, at: t0 + 300)
    _ = fresh.ingest(reading(speed: 400, dist: 2050, el: 1830, steps: 3080, kcal: 123), at: t0 + 301)
    #expect(fresh.totals?.distanceMeters == 50)
    // Once a walk starts, there is nothing left to carry over.
    #expect(fresh.carryOver == nil)
}

@Test func treadmillWithoutStepsAndNoStrapStepsHasNoSteps() {
    var tracker = WalkTracker()
    var events: [WalkEvent] = []
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestHeartRate(100, at: at)
        events += tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: nil), at: at)
    }
    #expect(tracker.totals?.steps == StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))
    if case .sample(let s) = events.last {
        #expect(s.treadmillSteps == nil)
    } else {
        Issue.record("expected a sample")
    }
}

@Test func onlyTheStrapCountingGivesTheStrapsSteps() {
    var tracker = WalkTracker()
    // 30 s at 2 steps a second. The strap's first reading only records its time, so it counts 58.
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: nil), at: at)
    }
    #expect(tracker.totals?.steps == StepSummary(shown: 58, treadmill: nil, strap: 58, disagreed: false))
    #expect(tracker.totals?.steps.showsWarning == false)
}

@Test func strapWithoutCadenceLeavesTheTreadmillsSteps() {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestHeartRate(100, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    #expect(tracker.totals?.steps == StepSummary(shown: 1060, treadmill: 1060, strap: nil, disagreed: false))
}

/// The tracker's saved state as an earlier version wrote it, before it noted which devices sent steps.
private func savedByEarlierVersion(_ tracker: WalkTracker) throws -> WalkTracker {
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tracker.state)) as! [String: Any]
    var walk = json["walk"] as! [String: Any]
    walk.removeValue(forKey: "treadmillSentSteps")
    walk.removeValue(forKey: "strapSentCadence")
    json["walk"] = walk
    return WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: JSONSerialization.data(withJSONObject: json)))
}

@Test func walkSavedBeforeStepSourcesWereNotedStillShowsItsSteps() throws {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(60, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    let restored = try savedByEarlierVersion(tracker)
    #expect(restored.totals?.steps == StepSummary(shown: 1058, treadmill: 1060, strap: 58, disagreed: false))
}

@Test func walkSavedBeforeStepSourcesWereNotedKeepsZeroTreadmillSteps() throws {
    // The MC11 sends 0 steps for its first half minute or so after it's switched on.
    var tracker = WalkTracker()
    for s in 0...10 {
        _ = tracker.ingest(reading(speed: 400, dist: 10 + s, el: s, steps: 0), at: t0 + Double(s))
    }
    var restored = try savedByEarlierVersion(tracker)
    #expect(restored.totals?.steps == StepSummary(shown: 0, treadmill: 0, strap: nil, disagreed: false))
    restored.restoredAfterRelaunch(at: t0 + 20)
    let events = restored.ingest(reading(speed: 400, dist: 30, el: 20, steps: 0), at: t0 + 21)
    if case .sample(let s) = events.last {
        #expect(s.treadmillSteps == 0)
    } else {
        Issue.record("expected a sample")
    }
}

@Test func strapSendingOnlyZeroCadenceCountsZeroSteps() {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(0, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: nil), at: at)
    }
    #expect(tracker.totals?.steps == StepSummary(shown: 0, treadmill: nil, strap: 0, disagreed: false))
    #expect(tracker.totals?.steps.showsWarning == false)
}

@Test func strapSendingOnlyZeroCadenceDisagreesWithACountingTreadmill() {
    var tracker = WalkTracker()
    for s in 0...30 {
        let at = t0 + Double(s)
        tracker.ingestCadence(0, at: at)
        _ = tracker.ingest(reading(speed: 400, dist: 100 + s, el: 100 + s, steps: 1000 + 2 * s), at: at)
    }
    #expect(tracker.totals?.steps == StepSummary(shown: 1060, treadmill: 1060, strap: 0, disagreed: true))
    #expect(tracker.totals?.steps.showsWarning == true)
}

// MARK: Step sources after a walk ends

/// Feeds 30 s of readings, with treadmill steps and strap cadence only when asked, starting at `start`.
private func walk30Seconds(_ tracker: inout WalkTracker, from start: Date, dist: Int, el: Int,
                           treadmillSteps: Bool, strap: Bool) -> [WalkEvent] {
    var events: [WalkEvent] = []
    for s in 0...30 {
        let at = start + Double(s)
        if strap { tracker.ingestCadence(60, at: at) }
        events += tracker.ingest(reading(speed: 400, dist: dist + s, el: el + s, steps: treadmillSteps ? 1000 + 2 * s : nil), at: at)
    }
    return events
}

@Test func walkAfterAStopNotesItsOwnStepSources() {
    var tracker = WalkTracker()
    _ = walk30Seconds(&tracker, from: t0, dist: 100, el: 100, treadmillSteps: true, strap: true)
    #expect(endedCount(tracker.treadmillStopped(at: t0 + 31) + tracker.ingest(reading(speed: 0, dist: 130, el: 130), at: t0 + 32)) == 1)
    _ = walk30Seconds(&tracker, from: t0 + 40, dist: 0, el: 0, treadmillSteps: false, strap: false)
    #expect(tracker.totals?.steps == StepSummary(shown: nil, treadmill: nil, strap: nil, disagreed: false))
}

@Test func walkAfterACounterDropNotesItsOwnStepSources() {
    var tracker = WalkTracker()
    _ = walk30Seconds(&tracker, from: t0, dist: 100, el: 100, treadmillSteps: false, strap: false)
    let events = walk30Seconds(&tracker, from: t0 + 31, dist: 0, el: 0, treadmillSteps: true, strap: false)
    #expect(endedCount(events) == 1)
    #expect(tracker.totals?.steps.treadmill != nil)
    #expect(tracker.totals?.steps.strap == nil)
}

@Test func walkThatCarriesOnWhereTheLastLeftOffNotesItsOwnStepSources() {
    var tracker = trackerAfterTimeout(on: treadmillA)
    tracker.treadmillConnected(id: treadmillA, at: t0 + 200)
    _ = walk30Seconds(&tracker, from: t0 + 201, dist: 2000, el: 1800, treadmillSteps: false, strap: true)
    // Only the new part counts, and only the strap counted steps in it.
    #expect(tracker.totals?.distanceMeters == 30)
    #expect(tracker.totals?.steps.treadmill == nil)
    #expect(tracker.totals?.steps.strap == 58)
}

@Test func walkInProgressSavedBeforeStepSourcesAndStopsWereNotedStillLoads() throws {
    var tracker = WalkTracker()
    _ = walk30Seconds(&tracker, from: t0, dist: 100, el: 100, treadmillSteps: true, strap: true)
    var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(tracker.state)) as? [String: Any])
    for key in ["stopRequestedAt", "pendingCounterDrop", "noReadingSinceDisconnect", "carryOver", "treadmillID"] {
        json.removeValue(forKey: key)
    }
    var walk = try #require(json["walk"] as? [String: Any])
    walk.removeValue(forKey: "treadmillSentSteps")
    walk.removeValue(forKey: "strapSentCadence")
    json["walk"] = walk
    var restored = WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: JSONSerialization.data(withJSONObject: json)))
    #expect(restored.totals == tracker.totals)
    #expect(restored.totals?.steps.treadmill == 1060)
    // It still ends when the treadmill says it stopped.
    #expect(endedCount(restored.treadmillStopped(at: t0 + 31) + restored.ingest(reading(speed: 0, dist: 130, el: 130), at: t0 + 32)) == 1)
}

// MARK: Choosing a different treadmill

/// A tracker partway through a walk on treadmill A, at 1,000 m and 10 minutes.
private func trackerWalkingOnA() -> WalkTracker {
    var tracker = WalkTracker()
    tracker.treadmillConnected(id: treadmillA, at: t0 - 1)
    _ = tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 900, kcal: 50), at: t0)
    return tracker
}

@Test func choosingAnotherTreadmillEndsTheWalkWithItsOwnTotals() {
    var tracker = trackerWalkingOnA()
    let events = tracker.treadmillChanged(at: t0 + 1)
    #expect(events.count == 1)
    if case .ended(let totals)? = events.first {
        #expect(totals.startedAt == t0 - 600)
        #expect(totals.distanceMeters == 1000)
        #expect(totals.movingSeconds == 600)
        #expect(totals.kilocalories == 50)
        #expect(totals.steps.treadmill == 900)
    } else {
        Issue.record("the walk should have ended")
    }
    #expect(tracker.isActive == false)
}

@Test func aBusierTreadmillChosenMidWalkStartsItsOwnWalk() {
    var tracker = trackerWalkingOnA()
    _ = tracker.treadmillChanged(at: t0 + 1)
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.treadmillConnected(id: treadmillB, at: t0 + 5)
    // Treadmill B has been running longer than A, so all its counters are higher.
    let events = tracker.ingest(reading(speed: 300, dist: 3000, el: 1800, steps: 4000, kcal: 150), at: t0 + 6)
    #expect(events.first == .started(at: t0 + 6 - 1800))
    #expect(tracker.totals?.distanceMeters == 3000)
    #expect(tracker.totals?.movingSeconds == 1800)
    #expect(tracker.totals?.steps.treadmill == 4000)
}

@Test func choosingAnotherTreadmillWhileTheBeltIsStoppingLetsTheNewOneStartAWalk() {
    var tracker = trackerWalkingOnA()
    _ = tracker.treadmillStopped(at: t0 + 1)
    #expect(endedCount(tracker.treadmillChanged(at: t0 + 2)) == 1)
    tracker.treadmillDisconnected(at: t0 + 2)
    tracker.treadmillConnected(id: treadmillB, at: t0 + 3)
    let events = tracker.ingest(reading(speed: 300, dist: 50, el: 30, steps: 60), at: t0 + 4)
    #expect(events.first == .started(at: t0 + 4 - 30))
    #expect(tracker.state.stopRequestedAt == nil)
}

@Test func choosingAnotherTreadmillWithNoWalkEndsNothing() {
    var tracker = WalkTracker()
    #expect(tracker.treadmillChanged(at: t0) == [])
    var ended = trackerAfterTimeout(on: treadmillA)
    #expect(ended.treadmillChanged(at: t0 + 200) == [])
}

@Test func theTreadmillIDIsTheOneThatConnectedMostRecently() {
    var tracker = WalkTracker()
    #expect(tracker.treadmillID == nil)
    tracker.treadmillConnected(id: treadmillA, at: t0)
    tracker.treadmillDisconnected(at: t0 + 1)
    #expect(tracker.treadmillID == treadmillA)
    tracker.treadmillConnected(id: treadmillB, at: t0 + 2)
    #expect(tracker.treadmillID == treadmillB)
}
