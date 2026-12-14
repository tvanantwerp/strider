import Foundation
import SwiftData
import Testing
import TreadmillCore
@testable import Strider

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func reading(distance: Int, elapsed: Int, steps: Int = 0) -> TreadmillReading {
    TreadmillReading(speedHundredthsKmh: 300, distanceMeters: distance, kilocalories: distance / 10, elapsedSeconds: elapsed, steps: steps)
}

/// A clock the test moves by hand, so the save throttle is real and predictable.
@MainActor private final class Clock {
    var now = t0
    func read() -> Date { now }
}

/// Feeds one reading to the tracker and hands the events to the recorder.
@MainActor private func feed(_ r: TreadmillReading, at time: Date, tracker: inout WalkTracker, recorder: WalkRecorder, clock: Clock) {
    clock.now = time
    let events = tracker.ingest(r, at: time)
    recorder.record(events, tracker: tracker)
}

@MainActor private func makeRecorder(_ container: ModelContainer, clock: Clock) -> WalkRecorder {
    WalkRecorder(context: ModelContext(container), now: clock.read)
}

@Test @MainActor func startedThenSamplesCreatesOneActiveWalk() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    var tracker = WalkTracker()
    feed(reading(distance: 10, elapsed: 5), at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    feed(reading(distance: 20, elapsed: 6), at: t0 + 1, tracker: &tracker, recorder: recorder, clock: clock)
    feed(reading(distance: 30, elapsed: 7), at: t0 + 2, tracker: &tracker, recorder: recorder, clock: clock)
    let walks = recorder.allWalks()
    #expect(walks.count == 1)
    #expect(walks[0].isActive)
    #expect(walks[0].samples.count == 3)
    #expect(walks[0].distanceMeters == 30)
    #expect(walks[0].trackerState != nil)
}

@Test @MainActor func endedWalkWithZeroDistanceIsDeleted() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    var tracker = WalkTracker()
    feed(TreadmillReading(speedHundredthsKmh: 300, distanceMeters: 0, kilocalories: 0, elapsedSeconds: 0, steps: 0),
         at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    #expect(recorder.allWalks().count == 1)
    tracker.treadmillDisconnected(at: t0 + 1)
    clock.now = t0 + 200
    recorder.record(tracker.tick(now: t0 + 200), tracker: tracker)
    #expect(recorder.allWalks().isEmpty)
}

@Test @MainActor func endedWalkIsFinalised() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    var tracker = WalkTracker()
    feed(reading(distance: 100, elapsed: 60, steps: 120), at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    feed(reading(distance: 150, elapsed: 90, steps: 180), at: t0 + 30, tracker: &tracker, recorder: recorder, clock: clock)
    let expected = tracker.totals!
    tracker.treadmillDisconnected(at: t0 + 31)
    clock.now = t0 + 200
    recorder.record(tracker.tick(now: t0 + 200), tracker: tracker)

    let walks = recorder.allWalks()
    #expect(walks.count == 1)
    let walk = walks[0]
    #expect(!walk.isActive)
    #expect(walk.endedAt == t0 + 200)
    #expect(walk.trackerState == nil)
    #expect(walk.startedAt == expected.startedAt)
    #expect(walk.distanceMeters == expected.distanceMeters)
    #expect(walk.movingSeconds == expected.movingSeconds)
    #expect(walk.kilocalories == expected.kilocalories)
    #expect(walk.treadmillSteps == expected.steps.treadmill)
    #expect(walk.shownSteps == expected.steps.shown)
    #expect(walk.strapSteps == expected.steps.strap)
    #expect(walk.stepsDisagreed == expected.steps.disagreed)
    #expect(walk.averageHeartRate == expected.averageHeartRate)
    #expect(walk.maxHeartRate == expected.maxHeartRate)
}

@Test @MainActor func activeWalkRestoresTrackerAfterRelaunch() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    var tracker = WalkTracker()
    feed(reading(distance: 10, elapsed: 5, steps: 10), at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    // More than 10 s later, so this reading is saved.
    feed(reading(distance: 50, elapsed: 20, steps: 60), at: t0 + 15, tracker: &tracker, recorder: recorder, clock: clock)
    let saved = tracker.totals
    // Too soon after the last save, so this reading stays unsaved.
    feed(reading(distance: 60, elapsed: 22, steps: 70), at: t0 + 17, tracker: &tracker, recorder: recorder, clock: clock)
    #expect(tracker.totals != saved)

    let relaunched = makeRecorder(container, clock: clock)
    var restored = relaunched.restoreTracker()
    #expect(restored.isActive)
    #expect(restored.totals == saved)

    clock.now = t0 + 40
    let events = restored.ingest(reading(distance: 80, elapsed: 30, steps: 100), at: t0 + 40)
    relaunched.record(events, tracker: restored)
    #expect(relaunched.allWalks().count == 1)
    #expect(relaunched.allWalks()[0].isActive)
}

@Test @MainActor func saveNowKeepsReadingsFromJustBeforeQuitting() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    var tracker = WalkTracker()
    feed(reading(distance: 10, elapsed: 5, steps: 10), at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    // Too soon after the first save, so this reading would stay unsaved without saveNow().
    feed(reading(distance: 20, elapsed: 7, steps: 20), at: t0 + 2, tracker: &tracker, recorder: recorder, clock: clock)
    recorder.saveNow()

    let relaunched = makeRecorder(container, clock: clock)
    let restored = relaunched.restoreTracker()
    #expect(restored.isActive)
    #expect(restored.totals == tracker.totals)
    #expect(relaunched.allWalks().count == 1)
    #expect(relaunched.allWalks()[0].samples.count == 2)
}

@Test @MainActor func restoreWithNoActiveWalkGivesFreshTracker() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let recorder = makeRecorder(container, clock: Clock())
    #expect(!recorder.restoreTracker().isActive)
}

@Test @MainActor func unusableSavedStateClosesTheOrphanedWalk() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let context = ModelContext(container)
    let walk = Walk(startedAt: t0)
    walk.distanceMeters = 500
    walk.trackerState = Data("not json".utf8)
    context.insert(walk)
    let sample = WalkSampleRecord(WalkSample(at: t0 + 90, speedHundredthsKmh: 300, distanceMeters: 500, treadmillSteps: 50, heartRate: nil, cadence: nil))
    context.insert(sample)
    sample.walk = walk
    try! context.save()

    let recorder = WalkRecorder(context: ModelContext(container))
    #expect(!recorder.restoreTracker().isActive)
    let walks = recorder.allWalks()
    #expect(walks.count == 1)
    #expect(!walks[0].isActive)
    #expect(walks[0].endedAt == t0 + 90)
    #expect(walks[0].trackerState == nil)
}

@Test @MainActor func unusableSavedStateDeletesOrphanWithNoDistance() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let context = ModelContext(container)
    context.insert(Walk(startedAt: t0))
    try! context.save()

    let recorder = WalkRecorder(context: ModelContext(container))
    #expect(!recorder.restoreTracker().isActive)
    #expect(recorder.allWalks().isEmpty)
}

/// UserDefaults that counts every write, in a throwaway suite.
///
/// Removing a value also calls `set(nil, forKey:)` inside Foundation, so only `set` is counted.
private final class CountingDefaults: UserDefaults {
    private(set) var writes = 0

    convenience init() {
        self.init(suiteName: "WalkRecorderTests-\(UUID().uuidString)")!
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        writes += 1
        super.set(value, forKey: defaultName)
    }
}

/// Ends a walk at 1,000 m and 600 s after 2 minutes disconnected, as of `t0 + 200`.
@MainActor private func walkThatTimedOut(recorder: WalkRecorder, clock: Clock) -> WalkTracker {
    var tracker = WalkTracker()
    feed(reading(distance: 1000, elapsed: 600, steps: 900), at: t0, tracker: &tracker, recorder: recorder, clock: clock)
    tracker.treadmillDisconnected(at: t0 + 1)
    clock.now = t0 + 200
    recorder.record(tracker.tick(now: t0 + 200), tracker: tracker)
    return tracker
}

@Test @MainActor func whereTheLastWalkLeftOffSurvivesARelaunch() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let defaults = CountingDefaults()
    let clock = Clock()
    let recorder = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: defaults)
    _ = walkThatTimedOut(recorder: recorder, clock: clock)
    #expect(recorder.allWalks().first?.isActive == false)

    // The app quits and starts again, and the treadmill's session carries on from where the walk ended.
    let relaunched = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: defaults)
    var restored = relaunched.restoreTracker()
    #expect(!restored.isActive)
    restored.treadmillConnected(at: t0 + 300)
    clock.now = t0 + 301
    relaunched.record(restored.ingest(reading(distance: 1050, elapsed: 630, steps: 950), at: t0 + 301), tracker: restored)
    #expect(restored.totals?.distanceMeters == 50)
    #expect(restored.totals?.movingSeconds == 30)
    #expect(relaunched.allWalks().first { $0.isActive }?.distanceMeters == 50)
}

@Test @MainActor func aNewSessionAfterARelaunchCountsInFull() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let defaults = CountingDefaults()
    let clock = Clock()
    let recorder = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: defaults)
    _ = walkThatTimedOut(recorder: recorder, clock: clock)

    let relaunched = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: defaults)
    var restored = relaunched.restoreTracker()
    clock.now = t0 + 301
    relaunched.record(restored.ingest(reading(distance: 40, elapsed: 25, steps: 30), at: t0 + 301), tracker: restored)
    #expect(restored.totals?.distanceMeters == 40)
}

@Test @MainActor func whereTheLastWalkLeftOffIsWrittenOnlyWhenItChanges() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let defaults = CountingDefaults()
    let clock = Clock()
    let recorder = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: defaults)
    var tracker = walkThatTimedOut(recorder: recorder, clock: clock)
    #expect(defaults.writes == 1)
    // A whole day of clock ticks between walks writes nothing more.
    for second in stride(from: 1, through: 24 * 3600, by: 60) {
        clock.now = t0 + 200 + TimeInterval(second)
        recorder.record(tracker.tick(now: clock.now), tracker: tracker)
    }
    #expect(defaults.writes == 1)
    // A new walk starts, so there is nothing to carry over any more: one more write.
    clock.now = t0 + 100_000
    recorder.record(tracker.ingest(reading(distance: 30, elapsed: 20), at: clock.now), tracker: tracker)
    recorder.record(tracker.ingest(reading(distance: 40, elapsed: 25), at: clock.now + 1), tracker: tracker)
    #expect(defaults.writes == 2)
}

@Test @MainActor func withoutDefaultsNothingIsKeptBetweenLaunches() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let clock = Clock()
    let recorder = makeRecorder(container, clock: clock)
    _ = walkThatTimedOut(recorder: recorder, clock: clock)
    #expect(makeRecorder(container, clock: clock).restoreTracker().carryOver == nil)
}
