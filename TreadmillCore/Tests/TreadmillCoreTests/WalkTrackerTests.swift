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
    restored.treadmillDisconnected(at: now)
    restored.strapDisconnected(at: now)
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

@Test func disconnectTimingSurvivesCodable() throws {
    var tracker = activeTracker()
    tracker.treadmillDisconnected(at: t0 + 1)
    tracker.macWillSleep(at: t0 + 61)
    var restored = WalkTracker(state: try JSONDecoder().decode(WalkTrackerState.self, from: JSONEncoder().encode(tracker.state)))
    restored.treadmillDisconnected(at: t0 + 5000)
    restored.macDidWake(at: t0 + 5000)
    // 60 awake seconds before sleep, so 60 more after waking ends the walk.
    #expect(restored.tick(now: t0 + 5059) == [])
    #expect(endedCount(restored.tick(now: t0 + 5060)) == 1)
}
