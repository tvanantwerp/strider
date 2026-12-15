import AppKit
import Foundation
import KeyboardShortcuts
import SwiftData
import Testing
import TreadmillCore
@testable import Strider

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
    let container: ModelContainer
    let settings: AppSettings
    let state: AppState

    /// - Parameter container: The walk store. Pass one that already holds an active walk to test a restore.
    init(
        units: UnitSystem = .imperial,
        container: ModelContainer = WalkRecorder.makeContainer(inMemory: true),
        treadmill: SavedDevice? = nil,
        heartRateMonitor: SavedDevice? = nil,
        carryOverDefaults: UserDefaults? = nil
    ) {
        self.container = container
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AppStateTests-\(UUID().uuidString)")!, savesChanges: false)
        settings.units = units
        settings.treadmill = treadmill
        settings.heartRateMonitor = heartRateMonitor
        self.settings = settings
        let recorder = WalkRecorder(context: ModelContext(container), now: clock.read, carryOverDefaults: carryOverDefaults)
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

@Test @MainActor func macTargetStaysTheBasisAfterTwoSeconds() async {
    let h = Harness(units: .imperial)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.speedUp()
    h.clock.now = t0 + 2
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 430)])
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

@Test @MainActor func strapIsWantedOnlyOnceAWalkStarts() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 0, distance: 0, elapsed: 0)
    #expect(!h.fake.strapWanted)
    h.beltReading(speed: 400)
    h.beltReading(speed: 400, distance: 101, elapsed: 61)
    #expect(h.fake.strapWantedCalls == [true])
}

@Test @MainActor func strapStaysWhileTheBeltIsPaused() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    #expect(h.state.beltState == .paused)
    #expect(h.fake.strapWantedCalls == [true])
}

@Test @MainActor func strapIsLetGoAsSoonAsTheTreadmillDisconnects() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.treadmillDisconnected)
    #expect(h.fake.strapWantedCalls == [true, false])
    h.fake.emit(.treadmillConnected)
    #expect(h.fake.strapWantedCalls == [true, false, true])
}

@Test @MainActor func strapIsLetGoWhenTheWalkEnds() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.fake.emit(.treadmillDisconnected)
    h.fake.emit(.treadmillConnected)
    #expect(h.fake.strapWanted)
    h.beltReading(speed: 0, distance: 0, elapsed: 0)
    #expect(h.state.beltState == .idle)
    #expect(!h.fake.strapWanted)
}

@Test @MainActor func strapIsLetGoAfter30SecondsWithoutSkinContact() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.strapConnected)
    h.fake.emit(.heartRate(110))
    h.fake.emit(.sensorContact(false))
    #expect(h.state.heartRate == nil)
    h.clock.now = t0 + 29
    h.state.tick()
    #expect(h.fake.strapWanted)
    h.clock.now = t0 + 30
    h.state.tick()
    #expect(h.fake.strapWantedCalls == [true, false])
}

@Test @MainActor func strapComesBackWhenTheBeltStartsAgainAfterBeingTakenOff() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.strapConnected)
    h.fake.emit(.sensorContact(false))
    h.clock.now = t0 + 30
    h.state.tick()
    h.fake.emit(.strapDisconnected)
    h.beltReading(speed: 400, distance: 110, elapsed: 70)
    #expect(!h.fake.strapWanted)
    h.beltReading(speed: 0, distance: 111, elapsed: 71)
    h.beltReading(speed: 160, distance: 112, elapsed: 72)
    #expect(h.fake.strapWantedCalls == [true, false, true])
}

@Test @MainActor func briefContactLossKeepsTheStrap() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.sensorContact(false))
    h.clock.now = t0 + 20
    h.fake.emit(.sensorContact(true))
    h.clock.now = t0 + 40
    h.state.tick()
    #expect(h.fake.strapWantedCalls == [true])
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

@Test @MainActor func primaryActionWhileTheBeltSlowsResumesOnceItStops() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.primaryAction()
    #expect(h.fake.sent == [.pause])
    #expect(h.state.beltState == .waitingToResume)
    #expect(h.state.beltNotice == "Resuming once the belt stops…")
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause, .startOrResume])
    #expect(h.state.beltNotice == nil)
    h.beltReading(speed: 160, distance: 103, elapsed: 62)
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

@Test @MainActor func plusAfterAResumeStepsFromTheRestartSpeed() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    await h.state.pauseOrResume()
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    h.beltReading(speed: 60, distance: 102, elapsed: 62)
    await h.state.speedUp()
    #expect(h.fake.sent == [.startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func resumeWhileTheBeltSlowsForgetsTheOldTargets() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.targetSpeed(560))
    await h.state.speedUp()
    await h.state.pauseOrResume()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.pauseOrResume()
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    h.beltReading(speed: 60, distance: 103, elapsed: 62)
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 570), .pause, .startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func aStartRefusedJustAfterAPauseIsTriedAgainWithoutAnError() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.pauseOrResume()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.pauseOrResume()
    h.fake.nextResult = .failed
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    #expect(h.state.message == nil)
    #expect(h.state.beltNotice == "Resuming once the treadmill is ready…")
    h.clock.now = t0 + 1
    h.state.tick()
    await h.state.commandsFinished()
    #expect(h.state.message == nil)
    h.fake.nextResult = .success
    h.clock.now = t0 + 2
    h.state.tick()
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause, .startOrResume, .startOrResume, .startOrResume])
    #expect(h.state.message == nil)
    #expect(h.state.beltState == .waitingToResume)
    #expect(h.state.beltNotice == nil)
}

@Test @MainActor func theStartErrorAppearsOnlyOnceTheTreadmillHasHadTimeToGetReady() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.pauseOrResume()
    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    h.fake.nextResult = .failed
    await h.state.pauseOrResume()
    for second in 1...4 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
        await h.state.commandsFinished()
        #expect(h.state.message == nil)
    }
    for second in 5...10 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
        await h.state.commandsFinished()
    }
    #expect(h.state.message == startFailedText)
    #expect(h.state.beltState == .paused)
    let starts = h.fake.sent.filter { $0 == .startOrResume }.count
    h.clock.now = t0 + 30
    h.state.tick()
    await h.state.commandsFinished()
    #expect(h.fake.sent.filter { $0 == .startOrResume }.count == starts)
}

@Test @MainActor func pressingAgainWhileWaitingCancelsTheResume() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.primaryAction()
    #expect(h.state.beltState == .waitingToResume)
    await h.state.primaryAction()
    #expect(h.state.beltState == .paused)
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    for second in 1...30 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
    }
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause])
}

/// Pauses a belt moving at 4.0 km/h, then presses Resume while it slows, so a resume is waiting.
@MainActor private func waitingToResume() async -> Harness {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.primaryAction()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.primaryAction()
    #expect(h.state.beltState == .waitingToResume)
    return h
}

/// Holds the app's command queue until `release()`, as a command waiting for the treadmill's answer would.
@MainActor private final class QueueHold {
    private let gate = AsyncStream<Void>.makeStream()

    init(_ state: AppState) {
        let stream = gate.stream
        state.inTurn { for await _ in stream {} }
    }

    func release() { gate.continuation.finish() }
}

/// Presses the panel's main button while the queue is held, and waits until the press has taken its turn.
@MainActor private func pressInTurn(_ state: AppState) async throws -> Task<Void, Never> {
    let press = Task { await state.primaryAction() }
    try await Task.sleep(for: .milliseconds(50))
    return press
}

@Test @MainActor func cancelResumeWinsOverAStartDecidedWhileItWaitedItsTurn() async throws {
    let h = await waitingToResume()
    let hold = QueueHold(h.state)
    let cancel = try await pressInTurn(h.state)
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    #expect(h.state.beltNotice == AppState.waitingForTheTreadmillText, "the start was decided before the cancel acted")
    hold.release()
    await cancel.value
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause])
    #expect(h.state.beltState == .paused)
}

@Test @MainActor func aRetryDecidedWhileCancelResumeWaitedItsTurnIsDropped() async throws {
    let h = await waitingToResume()
    h.fake.nextResult = .failed
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    h.fake.nextResult = .success
    let hold = QueueHold(h.state)
    let cancel = try await pressInTurn(h.state)
    h.clock.now = t0 + 1
    h.state.tick()
    #expect(h.state.beltState == .waitingToResume, "the retry was decided before the cancel acted")
    hold.release()
    await cancel.value
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause, .startOrResume])
    #expect(h.state.beltState == .paused)
}

@Test @MainActor func aStopFromTheTreadmillCancelsAWaitingResume() async {
    let h = await waitingToResume()
    h.fake.emit(.treadmillStopped)
    #expect(h.state.beltNotice == nil)
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    for second in 1...30 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
    }
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause])
    #expect(h.state.beltState == .idle)
}

@Test @MainActor func theSafetyKeyCancelsAWaitingResumeButKeepsTheWalk() async {
    let h = await waitingToResume()
    h.fake.emit(.treadmillStoppedBySafetyKey)
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    for second in 1...30 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
    }
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause])
    #expect(h.state.beltState == .paused)
}

@Test @MainActor func theMacSleepingCancelsAWaitingResume() async {
    let h = await waitingToResume()
    h.state.macWillSleep()
    h.clock.now = t0 + 2
    h.state.macDidWake()
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    h.state.tick()
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause])
    #expect(h.state.beltState == .paused)
}

@Test @MainActor func duringTheCountdownAfterAStartTheButtonCancelsInsteadOfStartingAgain() async {
    let h = await waitingToResume()
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    #expect(h.fake.sent == [.pause, .startOrResume])
    #expect(h.state.beltState == .waitingToResume)
    #expect(h.state.beltNotice == nil)
    await h.state.startWalk()
    #expect(h.fake.sent == [.pause, .startOrResume])
    await h.state.primaryAction()
    #expect(h.fake.sent == [.pause, .startOrResume, .pause])
    #expect(h.state.beltState == .paused)
}

@Test @MainActor func theCountdownEndsWhenTheBeltMoves() async {
    let h = await waitingToResume()
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    await h.state.commandsFinished()
    h.beltReading(speed: 60, distance: 103, elapsed: 62)
    #expect(h.state.beltState == .moving)
}

@Test @MainActor func aPauseAndResumeFromTheTreadmillsPanelCantLowerTheTarget() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.treadmillPaused)
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    await h.state.speedUp()
    #expect(h.state.beltState == .paused)
    h.beltReading(speed: 0, distance: 102, elapsed: 61)
    h.fake.emit(.treadmillStarted)
    h.beltReading(speed: 60, distance: 103, elapsed: 62)
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func plusAfterAStartFromIdleStepsFromTheRestartSpeed() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    await h.state.startWalk()
    h.beltReading(speed: 60)
    await h.state.speedUp()
    #expect(h.fake.sent == [.startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test @MainActor func doublePausePressNeverResumes() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.sendDelay = .milliseconds(50)
    let state = h.state
    let first = Task { await state.pauseOrResume() }
    let second = Task { await state.pauseOrResume() }
    await first.value
    await second.value
    #expect(h.fake.sent == [.pause, .pause])
}

@Test @MainActor func pauseHoldEndsWhenTheBeltSpeedsUpAgain() async {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    await h.state.pauseOrResume()
    h.beltReading(speed: 300, distance: 101, elapsed: 61)
    h.beltReading(speed: 250, distance: 102, elapsed: 62)
    #expect(h.state.beltState == .paused)
    h.beltReading(speed: 280, distance: 103, elapsed: 63)
    #expect(h.state.beltState == .moving)
    await h.state.pauseOrResume()
    #expect(h.fake.sent == [.pause, .pause])
}

@Test @MainActor func newerAnnouncedTargetBeatsAnEarlierMacTarget() async {
    let h = Harness(units: .metric)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 420)
    await h.state.speedUp()
    h.fake.emit(.targetSpeed(510))
    await h.state.speedUp()
    #expect(h.fake.sent == [.setSpeed(hundredthsKmh: 430), .setSpeed(hundredthsKmh: 520)])
}

@Test @MainActor func restoredWalkWakeAndTicksSendNothing() {
    let container = WalkRecorder.makeContainer(inMemory: true)
    let saver = WalkRecorder(context: ModelContext(container), now: { t0 })
    var saved = WalkTracker()
    saver.record(saved.ingest(TreadmillReading(
        speedHundredthsKmh: 400, distanceMeters: 500, kilocalories: 30, elapsedSeconds: 300, steps: 700
    ), at: t0), tracker: saved)

    let h = Harness(container: container)
    #expect(h.state.beltState == .paused)
    h.fake.emit(.treadmillConnected)
    // Called directly: a real sleep notification would reach every app state alive in other tests too.
    h.state.macWillSleep()
    h.state.macDidWake()
    for second in 1...5 {
        h.clock.now = t0 + TimeInterval(second)
        h.state.tick()
    }
    #expect(h.state.beltState == .paused)
    #expect(h.fake.sent == [])
}

@Test @MainActor func aStopFromTheTreadmillEndsTheWalkOnceTheBeltIsStill() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.fake.emit(.treadmillStopped)
    #expect(h.state.beltState == .moving)
    h.beltReading(speed: 0, distance: 505, elapsed: 301)
    #expect(h.state.beltState == .idle)
    #expect(h.state.totals == nil)
    let walks = h.state.allWalks()
    #expect(walks.count == 1)
    #expect(walks.first?.isActive == false)
    #expect(walks.first?.distanceMeters == 505)
    #expect(!h.fake.strapWanted)
    #expect(h.fake.sent == [])
}

@Test @MainActor func aSilentTreadmillAfterReconnectingKeepsItsWalk() {
    let h = Harness()
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.beltReading(speed: 0, distance: 500, elapsed: 300)
    h.fake.emit(.treadmillDisconnected)
    h.clock.now = t0 + 10
    h.state.tick()
    // A paused MC11 sends nothing after reconnecting, so the walk mustn't end after 2 minutes, or ever.
    h.fake.emit(.treadmillConnected)
    for hours in 1...10 {
        h.clock.now = t0 + TimeInterval(hours * 3600)
        h.state.tick()
    }
    #expect(h.state.beltState == .paused)
    #expect(h.state.totals?.distanceMeters == 500)
    #expect(h.fake.sent == [])
}

private let pretendTreadmill = SavedDevice(id: UUID(uuidString: "5CD1D151-08EE-4E17-B5C8-F16B94E5E814")!, name: "KS-AP-MC11")
private let otherTreadmill = SavedDevice(id: UUID(uuidString: "4BB93413-5642-4E20-9C2B-D0A4906B653B")!, name: "Office Treadmill")

/// Walks to 505 m on `pretendTreadmill` and stops, then relaunches the app with `treadmill` chosen
/// and sends a reading whose counters carry on from there.
@MainActor private func relaunchAfterAStop(choosing treadmill: SavedDevice) -> Harness {
    let defaults = UserDefaults(suiteName: "AppStateTests-\(UUID().uuidString)")!
    let h = Harness(treadmill: pretendTreadmill, carryOverDefaults: defaults)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.fake.emit(.treadmillStopped)
    h.beltReading(speed: 0, distance: 505, elapsed: 301)
    #expect(h.state.beltState == .idle)

    let relaunched = Harness(container: h.container, treadmill: treadmill, carryOverDefaults: defaults)
    relaunched.fake.emit(.treadmillConnected)
    relaunched.beltReading(speed: 400, distance: 520, elapsed: 310)
    return relaunched
}

@Test @MainActor func aWalkAfterAStopAndARelaunchCountsOnlyTheNewPart() {
    let relaunched = relaunchAfterAStop(choosing: pretendTreadmill)
    #expect(relaunched.state.totals?.distanceMeters == 15)
    #expect(relaunched.state.totals?.movingSeconds == 9)
}

@Test @MainActor func aWalkOnAnotherTreadmillAfterARelaunchCountsInFull() {
    let relaunched = relaunchAfterAStop(choosing: otherTreadmill)
    #expect(relaunched.state.totals?.distanceMeters == 520)
    #expect(relaunched.state.totals?.movingSeconds == 310)
}

/// Collects what `connectShortcuts` registers, instead of taking over real global keys.
@MainActor private final class ShortcutRecorder {
    var registered: [(name: KeyboardShortcuts.Name, command: @MainActor @Sendable () async -> Void)] = []

    func register(_ name: KeyboardShortcuts.Name, _ command: @escaping @MainActor @Sendable () async -> Void) {
        registered.append((name, command))
    }

    func command(for name: KeyboardShortcuts.Name) -> (@MainActor @Sendable () async -> Void)? {
        registered.first { $0.name == name }?.command
    }
}

@Test @MainActor func connectingShortcutsTwiceRegistersOnce() {
    let h = Harness()
    let shortcuts = ShortcutRecorder()
    h.state.connectShortcuts(using: shortcuts.register)
    h.state.connectShortcuts(using: shortcuts.register)
    #expect(shortcuts.registered.map(\.name) == [.speedUp, .speedDown, .pauseResume, .startWalk])
}

@Test @MainActor func shortcutsCallTheirOwnCommands() async throws {
    let h = Harness(units: .imperial)
    let shortcuts = ShortcutRecorder()
    h.state.connectShortcuts(using: shortcuts.register)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)

    try #require(shortcuts.command(for: .speedUp) != nil)
    await shortcuts.command(for: .speedUp)?()
    guard case .setSpeed(let up)? = h.fake.sent.last else { Issue.record("speed up sent \(h.fake.sent)"); return }
    #expect(up > 400)

    await shortcuts.command(for: .speedDown)?()
    guard case .setSpeed(let down)? = h.fake.sent.last else { Issue.record("speed down sent \(h.fake.sent)"); return }
    #expect(down < up)

    await shortcuts.command(for: .pauseResume)?()
    #expect(h.fake.sent.last == .pause)

    h.beltReading(speed: 0, distance: 101, elapsed: 61)
    await shortcuts.command(for: .startWalk)?()
    #expect(h.fake.sent.last == .startOrResume)
    #expect(h.fake.sent.count == 4)
}

@Test @MainActor func targetTheMacSetsOutranksAnOlderAnnouncedTarget() async {
    let h = Harness(units: .imperial)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400)
    h.fake.emit(.targetSpeed(400))
    await h.state.speedUp()
    await h.state.speedUp()
    h.beltReading(speed: 430, distance: 101, elapsed: 61)
    h.beltReading(speed: 430, distance: 102, elapsed: 62)
    h.clock.now = t0 + 5
    await h.state.speedDown()
    await h.state.speedDown()
    #expect(h.fake.sent == [
        .setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 430),
        .setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 400),
    ])
}

@Test @MainActor func firstConnectionFillsInAMissingName() {
    let id = UUID()
    let h = Harness(treadmill: SavedDevice(id: id, name: nil))
    h.fake.emit(.deviceNamed(.treadmill, id: id, name: "KS-AP-MC11"))
    #expect(h.settings.treadmill == SavedDevice(id: id, name: "KS-AP-MC11"))
}

@Test @MainActor func firstConnectionFillsInAMissingMonitorName() {
    let id = UUID()
    let h = Harness(heartRateMonitor: SavedDevice(id: id, name: nil))
    h.fake.emit(.deviceNamed(.heartRateMonitor, id: id, name: "HRMPro+:123456"))
    #expect(h.settings.heartRateMonitor?.name == "HRMPro+:123456")
}

@Test @MainActor func aNameNeverReplacesASavedOne() {
    let id = UUID()
    let h = Harness(treadmill: SavedDevice(id: id, name: "Office Treadmill"))
    h.fake.emit(.deviceNamed(.treadmill, id: id, name: "KS-AP-MC11"))
    #expect(h.settings.treadmill?.name == "Office Treadmill")
}

@Test @MainActor func aNameFromAnotherDeviceIsIgnored() {
    let id = UUID()
    let h = Harness(treadmill: SavedDevice(id: id, name: nil))
    h.fake.emit(.deviceNamed(.treadmill, id: UUID(), name: "KS-AP-MC11"))
    h.fake.emit(.deviceNamed(.heartRateMonitor, id: id, name: "KS-AP-MC11"))
    #expect(h.settings.treadmill == SavedDevice(id: id, name: nil))
    #expect(h.settings.heartRateMonitor == nil)
}

@Test @MainActor func aNameNeverChoosesADevice() {
    let h = Harness()
    h.fake.emit(.deviceNamed(.treadmill, id: UUID(), name: "KS-AP-MC11"))
    #expect(h.settings.treadmill == nil)
    #expect(h.fake.sent == [])
}

@Test @MainActor func bluetoothNoticeClearsWhenBluetoothComesBack() {
    let h = Harness(treadmill: SavedDevice(id: UUID(), name: "KS-AP-MC11"))
    h.fake.emit(.bluetooth(.off))
    #expect(h.state.connectionNotice == "Bluetooth is off. Turn it on to connect to the treadmill.")
    h.fake.emit(.bluetooth(.on))
    #expect(h.state.connectionNotice == "Treadmill not connected. Make sure it's switched on and nearby.")
    h.fake.emit(.treadmillConnected)
    #expect(h.state.connectionNotice == nil)
    #expect(h.fake.sent == [])
}

@Test @MainActor func noTreadmillChosenSaysToChooseOne() {
    let h = Harness()
    h.fake.emit(.bluetooth(.on))
    #expect(h.state.connectionNotice == "No treadmill chosen. Choose one in Settings.")
    #expect(h.fake.sent == [])
}

@Test @MainActor func bluetoothStateNeverBecomesACommandMessage() {
    let h = Harness(treadmill: SavedDevice(id: UUID(), name: nil))
    h.fake.emit(.bluetooth(.off))
    #expect(h.state.message == nil)
    #expect(h.state.bluetooth == .off)
    #expect(h.fake.sent == [])
}

// MARK: Choosing devices

@Test @MainActor func findingStartsAnEmptyListAndTellsTheLink() {
    let h = Harness()
    h.state.startFinding(.treadmill)
    #expect(h.state.finding == .treadmill)
    #expect(h.state.foundDevices.devices.isEmpty)
    #expect(h.fake.findingKinds == [.treadmill])
    #expect(h.fake.sent == [])
}

@Test @MainActor func sightingsFillTheList() {
    let h = Harness(); let a = UUID(), b = UUID()
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: b, name: nil, rssi: -80))
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "KS-AP-MC11", rssi: -50))
    #expect(h.state.foundDevices.devices.map(\.id) == [a, b])
}

@Test @MainActor func sightingsOfTheOtherKindAreIgnored() {
    let h = Harness()
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: UUID(), name: "HRMPro+:123456", rssi: -50))
    #expect(h.state.foundDevices.devices.isEmpty)
}

@Test @MainActor func sightingsWhenNotFindingAreIgnored() {
    let h = Harness()
    h.fake.emit(.deviceSeen(.treadmill, id: UUID(), name: "KS-AP-MC11", rssi: -50))
    #expect(h.state.foundDevices.devices.isEmpty)
    h.state.startFinding(.treadmill)
    h.state.stopFinding()
    h.fake.emit(.deviceSeen(.treadmill, id: UUID(), name: "KS-AP-MC11", rssi: -50))
    #expect(h.state.foundDevices.devices.isEmpty)
}

@Test @MainActor func findingAgainStartsAFreshList() {
    let h = Harness()
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: UUID(), name: "KS-AP-MC11", rssi: -50))
    h.state.stopFinding()
    h.state.startFinding(.heartRateMonitor)
    #expect(h.state.foundDevices.devices.isEmpty)
    #expect(h.fake.findingKinds == [.treadmill, .heartRateMonitor])
    #expect(h.fake.sent == [])
}

@Test @MainActor func seeingDevicesNeverChoosesOne() {
    let h = Harness()
    h.state.startFinding(.treadmill)
    for _ in 0..<5 { h.fake.emit(.deviceSeen(.treadmill, id: UUID(), name: "KS-AP-MC11", rssi: -40)) }
    #expect(h.settings.treadmill == nil)
    #expect(h.fake.used.isEmpty)
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingSavesTheDeviceAndUsesIt() {
    let h = Harness(); let a = UUID()
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "KS-AP-MC11", rssi: -50))
    h.state.choose(h.state.findRows[0])
    #expect(h.settings.treadmill == SavedDevice(id: a, name: "KS-AP-MC11"))
    #expect(h.fake.used == [FakeLink.UsedDevice(kind: .treadmill, id: a)])
    #expect(h.state.finding == nil)
    #expect(h.fake.stopFindingCount == 1)
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingAnUnnamedMonitorSavesNoNameAndLeavesTheTreadmillAlone() {
    let treadmill = SavedDevice(id: UUID(), name: "KS-AP-MC11")
    let h = Harness(treadmill: treadmill); let m = UUID()
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: m, name: nil, rssi: -60))
    h.state.choose(h.state.findRows[0])
    #expect(h.settings.heartRateMonitor == SavedDevice(id: m, name: nil))
    #expect(h.settings.treadmill == treadmill)
    #expect(h.fake.used == [FakeLink.UsedDevice(kind: .heartRateMonitor, id: m)])
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingTheSavedTreadmillAsTheHeartRateMonitorDoesNothing() {
    let a = UUID()
    let h = Harness(treadmill: SavedDevice(id: a, name: "KS-AP-MC11"))
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: a, name: "KS-AP-MC11", rssi: -50))
    h.state.choose(h.state.findRows[0])
    #expect(h.settings.heartRateMonitor == nil)
    #expect(h.fake.used.isEmpty)
    #expect(h.state.finding == nil)
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingTheSavedMonitorAsTheTreadmillDoesNothing() {
    let a = UUID()
    let h = Harness(heartRateMonitor: SavedDevice(id: a, name: "HRMPro+:123456"))
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "HRMPro+:123456", rssi: -50))
    h.state.choose(h.state.findRows[0])
    #expect(h.settings.treadmill == nil)
    #expect(h.fake.used.isEmpty)
    #expect(h.state.finding == nil)
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingWhenNotFindingDoesNothing() {
    let h = Harness()
    h.state.choose(FindRow(id: UUID(), name: "KS-AP-MC11", signal: .strong, status: .available))
    #expect(h.settings.treadmill == nil)
    #expect(h.fake.used.isEmpty)
    #expect(h.fake.sent == [])
}

@Test @MainActor func choosingTheDeviceAlreadyChosenEndsFindingWithoutUsingItAgain() {
    let a = UUID()
    let saved = SavedDevice(id: a, name: "KS-AP-MC11")
    let h = Harness(treadmill: saved)
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "KS-AP-MC11", rssi: -50))
    h.state.choose(h.state.findRows[0])
    #expect(h.settings.treadmill == saved)
    #expect(h.fake.used.isEmpty)
    #expect(h.state.finding == nil)
    #expect(h.fake.stopFindingCount == 1)
    #expect(h.fake.sent == [])
}

/// Walks to 500 m on `pretendTreadmill`, then chooses `otherTreadmill` in the Find list.
@MainActor private func chooseAnotherTreadmillMidWalk() -> Harness {
    let h = Harness(treadmill: pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: otherTreadmill.id, name: otherTreadmill.name, rssi: -50))
    h.state.choose(h.state.findRows.first { $0.id == otherTreadmill.id }!)
    return h
}

@Test @MainActor func choosingAnotherTreadmillMidWalkEndsTheWalk() {
    let h = chooseAnotherTreadmillMidWalk()
    #expect(h.state.beltState == .idle)
    #expect(h.state.totals == nil)
    let walks = h.state.allWalks()
    #expect(walks.count == 1)
    #expect(walks.first?.isActive == false)
    #expect(walks.first?.distanceMeters == 500)
    #expect(h.fake.sent == [])
}

@Test @MainActor func aBusierTreadmillChosenMidWalkGetsItsOwnWalk() {
    let h = chooseAnotherTreadmillMidWalk()
    h.fake.emit(.treadmillDisconnected)
    h.fake.emit(.treadmillConnected)
    // The new treadmill has been running longer, so its counters are all higher than the old walk's.
    h.beltReading(speed: 300, distance: 2000, elapsed: 1200)
    #expect(h.state.totals?.distanceMeters == 2000)
    #expect(h.state.totals?.movingSeconds == 1200)
    let walks = h.state.allWalks().sorted { $0.distanceMeters < $1.distanceMeters }
    #expect(walks.map(\.distanceMeters) == [500, 2000])
    #expect(walks.map(\.isActive) == [false, true])
}

@Test @MainActor func choosingAnotherTreadmillMidWalkLetsGoOfTheStrap() {
    let h = Harness(treadmill: pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    #expect(h.fake.strapWanted)
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: otherTreadmill.id, name: otherTreadmill.name, rssi: -50))
    h.state.choose(h.state.findRows.first { $0.id == otherTreadmill.id }!)
    #expect(!h.fake.strapWanted)
}

@Test @MainActor func choosingTheSameTreadmillMidWalkKeepsTheWalk() {
    let h = Harness(treadmill: pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: pretendTreadmill.id, name: pretendTreadmill.name, rssi: -50))
    h.state.choose(h.state.findRows.first { $0.id == pretendTreadmill.id }!)
    #expect(h.state.beltState == .moving)
    #expect(h.state.totals?.distanceMeters == 500)
    #expect(h.state.allWalks().map(\.isActive) == [true])
}

@Test @MainActor func forgettingAndChoosingTheSameTreadmillAgainMidWalkKeepsTheWalk() {
    let h = Harness(treadmill: pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.state.forget(.treadmill)
    h.fake.emit(.treadmillDisconnected)
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: pretendTreadmill.id, name: pretendTreadmill.name, rssi: -50))
    h.state.choose(h.state.findRows.first { $0.id == pretendTreadmill.id }!)
    #expect(h.settings.treadmill == pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 700, elapsed: 400)
    #expect(h.state.beltState == .moving)
    #expect(h.state.totals?.distanceMeters == 700)
    let walks = h.state.allWalks()
    #expect(walks.count == 1)
    #expect(walks.first?.isActive == true)
}

@Test @MainActor func choosingAHeartRateMonitorMidWalkKeepsTheWalk() {
    let h = Harness(treadmill: pretendTreadmill)
    h.fake.emit(.treadmillConnected)
    h.beltReading(speed: 400, distance: 500, elapsed: 300)
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: UUID(), name: "HRMPro+:123456", rssi: -60))
    h.state.choose(h.state.findRows[0])
    #expect(h.state.beltState == .moving)
    #expect(h.state.totals?.distanceMeters == 500)
}

@Test @MainActor func stoppingTwiceTellsTheLinkOnce() {
    let h = Harness()
    h.state.startFinding(.treadmill)
    h.state.stopFinding()
    h.state.stopFinding()
    #expect(h.fake.stopFindingCount == 1)
    #expect(h.fake.sent == [])
}

@Test @MainActor func findRowsAreEmptyWhenNotFinding() {
    let h = Harness(treadmill: SavedDevice(id: UUID(), name: "KS-AP-MC11"))
    #expect(h.state.findRows.isEmpty)
}

@Test @MainActor func findRowsPutTheChosenTreadmillFirstEvenWhenNotSeen() {
    let chosen = UUID(), a = UUID()
    let h = Harness(treadmill: SavedDevice(id: chosen, name: "KS-AP-MC11"))
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "Other Treadmill", rssi: -50))
    #expect(h.state.findRows == [
        FindRow(id: chosen, name: "KS-AP-MC11", signal: nil, status: .inUse),
        FindRow(id: a, name: "Other Treadmill", signal: .strong, status: .available),
    ])
}

@Test @MainActor func findRowsMarkTheTreadmillInTheMonitorList() {
    let treadmill = UUID(), monitor = UUID(), strap = UUID()
    let h = Harness(treadmill: SavedDevice(id: treadmill, name: "KS-AP-MC11"),
                    heartRateMonitor: SavedDevice(id: monitor, name: "HRMPro+:123456"))
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: treadmill, name: "KS-AP-MC11", rssi: -50))
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: strap, name: "Chest Strap", rssi: -80))
    #expect(h.state.findRows.map(\.id) == [monitor, treadmill, strap])
    #expect(h.state.findRows.map(\.status) == [.inUse, .chosenAsOtherKind, .available])
}

@Test @MainActor func choosingARowMarkedAsTheOtherKindChangesNothing() {
    let monitor = UUID()
    let h = Harness(heartRateMonitor: SavedDevice(id: monitor, name: "HRMPro+:123456"))
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: monitor, name: "HRMPro+:123456", rssi: -50))
    let row = h.state.findRows[0]
    #expect(row.status == .chosenAsOtherKind)
    #expect(!row.canBeChosen)
    h.state.choose(row)
    #expect(h.settings.treadmill == nil)
    #expect(h.fake.used.isEmpty)
}

@Test @MainActor func choosingAnotherDeviceMovesTheInUseMark() {
    let old = UUID(), new = UUID()
    let h = Harness(treadmill: SavedDevice(id: old, name: "Old"))
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: new, name: "New", rssi: -50))
    h.state.choose(h.state.findRows[1])
    #expect(h.settings.treadmill == SavedDevice(id: new, name: "New"))
    h.state.startFinding(.treadmill)
    #expect(h.state.findRows == [FindRow(id: new, name: "New", signal: nil, status: .inUse)])
}

@Test @MainActor func seeingTheChosenDeviceUnderANewNameSavesTheNewName() {
    let a = UUID()
    let h = Harness(treadmill: SavedDevice(id: a, name: "Old Name"))
    h.state.startFinding(.treadmill)
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "New Name", rssi: -50))
    #expect(h.settings.treadmill == SavedDevice(id: a, name: "New Name"))
    #expect(h.state.findRows.map(\.name) == ["New Name"])
    #expect(h.fake.used.isEmpty)
}

@Test @MainActor func seeingTheDeviceChosenAsTheOtherKindUnderANewNameSavesItToo() {
    let a = UUID()
    let h = Harness(treadmill: SavedDevice(id: a, name: "Old Name"))
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: a, name: "New Name", rssi: -50))
    #expect(h.settings.treadmill == SavedDevice(id: a, name: "New Name"))
    #expect(h.settings.heartRateMonitor == nil)
}

@Test @MainActor func aMissingOrEmptyNameNeverBlanksTheSavedOne() {
    let a = UUID()
    let h = Harness(heartRateMonitor: SavedDevice(id: a, name: "HRMPro+:123456"))
    h.state.startFinding(.heartRateMonitor)
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: a, name: nil, rssi: -50))
    h.fake.emit(.deviceSeen(.heartRateMonitor, id: a, name: "", rssi: -50))
    #expect(h.settings.heartRateMonitor == SavedDevice(id: a, name: "HRMPro+:123456"))
}

@Test @MainActor func aSightingWhenNotFindingNeverRenamesTheSavedDevice() {
    let a = UUID()
    let h = Harness(treadmill: SavedDevice(id: a, name: "Old Name"))
    h.fake.emit(.deviceSeen(.treadmill, id: a, name: "New Name", rssi: -50))
    #expect(h.settings.treadmill == SavedDevice(id: a, name: "Old Name"))
}

@Test @MainActor func leavingSettingsStopsTheSearchThroughTheAppsWiring() {
    let h = Harness(); let model = MainWindowModel()
    model.stopFindingWhenSettingsGoesAway(for: h.state)
    model.tab = .settings
    h.state.startFinding(.treadmill)
    model.show(.now)
    #expect(h.state.finding == nil)
    #expect(h.fake.stopFindingCount == 1)
}

@Test @MainActor func closingTheWindowStopsTheSearchThroughTheAppsWiring() {
    let h = Harness(); let model = MainWindowModel()
    model.stopFindingWhenSettingsGoesAway(for: h.state)
    model.tab = .settings
    h.state.startFinding(.heartRateMonitor)
    model.windowDidClose()
    #expect(h.state.finding == nil)
    #expect(h.fake.stopFindingCount == 1)
}
