import Foundation
import SwiftData
import Testing
import TreadmillCore
@testable import TreadmillController

@Test @MainActor func fakeLinkRecordsCommands() async throws {
    let fake = FakeLink()
    try await fake.send(.pause)
    #expect(fake.sent == [.pause])
}

@Test @MainActor func fakeLinkRecordsThenRejects() async {
    let fake = FakeLink()
    fake.nextResult = .controlNotPermitted
    await #expect(throws: LinkError.rejected(.controlNotPermitted)) { try await fake.send(.startOrResume) }
    #expect(fake.sent == [.startOrResume])
}

private let t0 = Date(timeIntervalSince1970: 1_000_000)

/// A clock the test moves by hand.
@MainActor private final class Clock {
    var now = t0
    func read() -> Date { now }
}

/// An app state wired to a fake link, an in-memory walk store and a hand-moved clock.
@MainActor private struct Harness {
    let fake = FakeLink()
    let clock = Clock()
    let container = WalkRecorder.makeContainer(inMemory: true)
    let state: AppState

    init(units: UnitSystem = .imperial) {
        let suite = "AppStateTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = AppSettings(defaults: defaults)
        settings.units = units
        defaults.removePersistentDomain(forName: suite)
        let recorder = WalkRecorder(context: ModelContext(container), now: clock.read)
        state = AppState(link: fake, recorder: recorder, settings: settings, now: clock.read)
    }

    /// Sends one treadmill reading with the belt at `speed`.
    func beltReading(speed: Int, distance: Int = 100, elapsed: Int = 60) {
        fake.emit(.reading(TreadmillReading(
            speedHundredthsKmh: speed, distanceMeters: distance, kilocalories: 5, elapsedSeconds: elapsed, steps: 150
        )))
    }
}

private let startFailedText = "Couldn't start the belt from the Mac. Use the treadmill's own buttons."

@Test @MainActor func connectingSendsNoCommands() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    for second in 0..<5 {
        h.clock.now = t0 + TimeInterval(second)
        h.beltReading(speed: 400, distance: 100 + second, elapsed: 60 + second)
    }
    h.fake.emit(.treadmillDisconnected)
    h.fake.emit(.treadmillConnected)
    #expect(h.fake.sent == [])
}

@Test @MainActor func rapidSpeedUpsStepFromLastTarget() async {
    let h = Harness(units: .imperial)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.speedUp()
    await h.state.speedUp()
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 430), .setSpeed(hundredthsKmh: 450)])
}

@Test @MainActor func overlappingSpeedUpsWaitForEachOther() async {
    let h = Harness(units: .imperial)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.sendDelay = .milliseconds(50)
    let state = h.state
    let first = Task { await state.speedUp() }
    let second = Task { await state.speedUp() }
    await first.value
    await second.value
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 430)])
}

@Test @MainActor func sentTargetIsForgottenAfterTwoSeconds() async {
    let h = Harness(units: .imperial)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.speedUp()
    h.clock.now = t0 + 2
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 420)])
}

@Test @MainActor func rejectedSpeedIsNotUsedAsTheBasis() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.nextResult = .controlNotPermitted
    await h.state.speedUp()
    h.fake.nextResult = .success
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 410), .setSpeed(hundredthsKmh: 410)])
}

@Test @MainActor func announcedTargetIsTheBasisWhileTheBeltCatchesUp() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.targetSpeed(560))
    h.beltReading(speed: 420, distance: 101, elapsed: 61)
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 570)])
}

@Test @MainActor func announcedTargetIsForgottenWhenTheBeltStops() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.targetSpeed(560))
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    h.beltReading(speed: 160, distance: 102, elapsed: 62)
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func announcedTargetIsForgottenWhenTheTreadmillDisconnects() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.targetSpeed(560))
    h.fake.emit(.treadmillDisconnected)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 101, elapsed: 61)
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 410)])
}

@Test @MainActor func speedButtonsDoNothingUnlessBeltMoving() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 0)
    #expect(h.state.beltState == .paused)
    await h.state.speedUp()
    await h.state.speedDown()
    #expect(h.fake.sent == [])
}

@Test @MainActor func beltIsPausedAfterADisconnectUntilANewReading() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    #expect(h.state.beltState == .moving)
    h.fake.emit(.treadmillDisconnected)
    #expect(h.state.beltState == .paused)
    h.fake.emit(.treadmillConnected)
    #expect(h.state.beltState == .paused)
    await h.state.speedUp()
    #expect(h.fake.sent == [])
}

@Test @MainActor func idleShortcutDoesNotStartBelt() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    #expect(h.state.beltState == .idle)
    await h.state.pauseOrResume()
    #expect(h.fake.sent == [])
}

@Test @MainActor func primaryActionPausesWhenMovingAndResumesWhenPaused() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    #expect(h.fake.sent == [.pause])
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    await h.state.primaryAction()
    #expect(h.fake.sent == [.pause, .startOrResume])
}

@Test @MainActor func primaryActionStartsWhenIdle() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    await h.state.primaryAction()
    #expect(h.fake.sent == [.startOrResume])
}

@Test @MainActor func startWalkDoesNothingWhileMoving() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.startWalk()
    #expect(h.fake.sent == [])
}

@Test @MainActor func startFailureShowsMessage() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.fake.nextResult = .controlNotPermitted
    await h.state.startWalk()
    #expect(h.fake.sent == [.startOrResume])
    #expect(h.state.message == startFailedText)
}

@Test @MainActor func resumeFailureShowsMessage() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 0)
    h.fake.nextResult = .failed
    await h.state.pauseOrResume()
    #expect(h.fake.sent == [.startOrResume])
    #expect(h.state.message == startFailedText)
}

@Test @MainActor func readingsFlowIntoTotals() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    let spec = TreadmillReading(speedHundredthsKmh: 400, distanceMeters: 7840, kilocalories: 564, elapsedSeconds: 7060, steps: 11725)
    h.fake.emit(.reading(spec))
    #expect(h.state.totals?.distanceMeters == 7840)
    #expect(h.state.latest == spec)
    #expect(h.state.liveSamples.count == 1)
    #expect(h.state.beltState == .moving)
    #expect(h.state.treadmillConnected)
}

@Test @MainActor func strapEventsUpdateHeartRate() {
    let h = Harness()
    h.fake.emit(.strapConnected)
    h.fake.emit(.heartRate(112))
    #expect(h.state.strapConnected)
    #expect(h.state.heartRate == 112)
    h.fake.emit(.strapDisconnected)
    #expect(!h.state.strapConnected)
    #expect(h.state.heartRate == nil)
}

@Test @MainActor func speedButtonsDoNothingWhileTheBeltSlowsAfterAMacPause() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.pauseOrResume()
    #expect(h.state.beltState == .paused)
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    #expect(h.state.beltState == .paused)
    await h.state.speedUp()
    await h.state.speedDown()
    #expect(h.fake.sent == [.pause])
}

@Test @MainActor func pauseHoldEndsWhenTheBeltStops() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    h.beltReading(speed: 160, distance: 102, elapsed: 62)
    #expect(h.state.beltState == .moving)
    await h.state.speedUp()
    #expect(h.fake.sent == [.pause, .setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func primaryActionDuringPauseHoldResumes() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.primaryAction()
    #expect(h.fake.sent == [.pause, .startOrResume])
    h.beltReading(speed: 250, distance: 102, elapsed: 62)
    #expect(h.state.beltState == .moving)
}

@Test @MainActor func failedPauseDoesNotHoldTheBeltAsPaused() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.nextResult = .failed
    await h.state.pauseOrResume()
    #expect(h.state.beltState == .moving)
}
