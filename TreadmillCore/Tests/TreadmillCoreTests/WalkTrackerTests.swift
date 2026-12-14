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

@Test func counterResetDuringBreakAddsStretch() {
    var tracker = WalkTracker()
    var events: [WalkEvent] = []
    events += tracker.ingest(reading(speed: 400, dist: 1000, el: 600, steps: 1500, kcal: 70), at: t0)
    events += tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0, kcal: 0), at: t0 + 1)
    events += tracker.ingest(reading(speed: 400, dist: 200, el: 120, steps: 300, kcal: 14), at: t0 + 60)
    #expect(tracker.totals?.distanceMeters == 1200)
    #expect(tracker.totals?.movingSeconds == 720)
    #expect(tracker.totals?.kilocalories == 84)
    #expect(tracker.totals?.steps.treadmill == 1800)
    #expect(endedCount(events) == 0)
    if case .sample(let last) = events.last {
        #expect(last.distanceMeters == 1200)
        #expect(last.treadmillSteps == 1800)
    } else {
        Issue.record("last event should be a sample")
    }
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
    // A later counter reset still adds on top of the new part only.
    _ = tracker.ingest(reading(speed: 400, dist: 1160, el: 701, steps: 1102, kcal: 58), at: t0 + 501)
    _ = tracker.ingest(reading(speed: 0, dist: 0, el: 0, steps: 0), at: t0 + 502)
    _ = tracker.ingest(reading(speed: 400, dist: 40, el: 30, steps: 50, kcal: 2), at: t0 + 600)
    #expect(tracker.totals?.distanceMeters == 200)
    #expect(tracker.totals?.movingSeconds == 131)
    #expect(tracker.totals?.steps.treadmill == 252)
    #expect(tracker.totals?.kilocalories == 10)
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
