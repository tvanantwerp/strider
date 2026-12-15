import Foundation
import Testing
@testable import TreadmillCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

/// A belt controller driven the way the app drives it: every command it asks for is answered
/// straight away (accepted unless the test says otherwise), and the answer goes back in.
private struct Run {
    var belt: BeltController
    var now = t0
    /// Every action the controller asked for, in order.
    var actions: [BeltController.Action] = []
    /// How the next commands are answered: true accepts, false refuses, nil leaves them unanswered.
    var answer: Bool? = true

    init(treadmill: TreadmillProfile = .mc11) {
        belt = BeltController(treadmill: treadmill)
    }

    var sent: [ControlCommand] {
        actions.compactMap { if case .send(let command) = $0 { command } else { nil } }
    }

    var startFailedReports: Int {
        actions.filter { $0 == .reportStartFailed }.count
    }

    mutating func on(_ event: BeltController.Event) {
        let new = belt.handle(event, at: now)
        actions += new
        guard let answer else { return }
        for case .send(let command) in new {
            on(answer ? .commandSucceeded(command) : .commandFailed(command))
        }
    }

    mutating func press(_ press: BeltController.Press) { on(.pressed(press)) }
    mutating func reading(_ speed: Int) { on(.reading(speedHundredthsKmh: speed)) }

    /// Moves the clock on and ticks once.
    mutating func wait(_ seconds: TimeInterval) {
        now += seconds
        on(.tick)
    }

    /// A belt moving at `speed` that nobody has paused.
    static func moving(at speed: Int, treadmill: TreadmillProfile = .mc11) -> Run {
        var run = Run(treadmill: treadmill)
        run.reading(speed)
        return run
    }

    /// A belt the owner paused from 400, with one reading of 300 as it slows.
    static func slowingAfterAPause() -> Run {
        var run = moving(at: 400)
        run.press(.pause)
        run.reading(300)
        return run
    }
}

// MARK: Speed

@Test func speedUpStepsFromTheReadingWhenNoTargetIsKnown() {
    var run = Run.moving(at: 400)
    run.press(.speedUp(.metric))
    run.press(.speedDown(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 410), .setSpeed(hundredthsKmh: 400)])
}

@Test func rapidSpeedUpsStepFromTheLastTargetTheTreadmillAccepted() {
    var run = Run.moving(at: 400)
    for _ in 0..<3 { run.press(.speedUp(.imperial)) }
    #expect(run.sent == [.setSpeed(hundredthsKmh: 420), .setSpeed(hundredthsKmh: 430), .setSpeed(hundredthsKmh: 450)])
}

@Test func aRefusedSpeedIsNotUsedAsTheBasis() {
    var run = Run.moving(at: 400)
    run.answer = false
    run.press(.speedUp(.metric))
    run.answer = true
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 410), .setSpeed(hundredthsKmh: 410)])
}

@Test func anAnnouncedTargetIsTheBasisWhileTheBeltCatchesUp() {
    var run = Run.moving(at: 400)
    run.on(.targetAnnounced(hundredthsKmh: 560))
    run.reading(420)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 570)])
}

@Test func aNewerAnnouncedTargetBeatsAnEarlierMacTarget() {
    var run = Run.moving(at: 420)
    run.press(.speedUp(.metric))
    run.on(.targetAnnounced(hundredthsKmh: 510))
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 430), .setSpeed(hundredthsKmh: 520)])
}

@Test func theAnnouncedTargetIsForgottenWhenTheBeltStops() {
    var run = Run.moving(at: 400)
    run.on(.targetAnnounced(hundredthsKmh: 560))
    run.reading(0)
    run.reading(160)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 170)])
}

@Test func everythingIsForgottenWhenTheTreadmillDisconnects() {
    var run = Run.moving(at: 400)
    run.on(.targetAnnounced(hundredthsKmh: 560))
    run.on(.disconnected)
    #expect(run.belt.state == .stopped(since: nil))
    #expect(!run.belt.isBeltMoving)
    run.press(.speedUp(.metric))
    run.reading(400)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 410)])
}

@Test func speedPressesDoNothingUnlessTheBeltIsMoving() {
    var run = Run()
    run.press(.speedUp(.metric))
    run.reading(0)
    run.press(.speedDown(.metric))
    #expect(run.sent == [])
    #expect(!run.belt.isBeltMoving)
}

@Test func aSpeedPressThatChangesNothingSendsNothing() {
    var run = Run.moving(at: 1200)
    run.press(.speedUp(.metric))
    #expect(run.sent == [])
}

@Test func theSpeedRangeComesFromTheTreadmill() {
    let small = TreadmillProfile(speedRange: SpeedRange(minimum: 50, maximum: 600, increment: 50), restartSpeed: 100)
    var run = Run.moving(at: 400, treadmill: small)
    run.press(.speedUp(.metric))
    run.press(.speedUp(.metric))
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 450), .setSpeed(hundredthsKmh: 500), .setSpeed(hundredthsKmh: 550)])
}

// MARK: Pausing

@Test func pauseIsSentAndTheBeltCountsAsPausedOnceAccepted() {
    var run = Run.moving(at: 400)
    run.press(.pause)
    #expect(run.sent == [.pause])
    #expect(run.belt.state == .pausing(lastSpeed: nil))
    #expect(!run.belt.isBeltMoving)
}

@Test func aRefusedPauseLeavesTheBeltMoving() {
    var run = Run.moving(at: 400)
    run.answer = false
    run.press(.pause)
    #expect(run.belt.isBeltMoving)
    #expect(run.startFailedReports == 0)
}

@Test func speedPressesDoNothingWhileTheBeltSlowsAfterAPause() {
    var run = Run.slowingAfterAPause()
    run.press(.speedUp(.metric))
    run.press(.speedDown(.metric))
    #expect(run.sent == [.pause])
}

@Test func twoQuickPausePressesNeverStartTheBelt() {
    var run = Run.moving(at: 400)
    run.answer = nil
    run.press(.pause)
    run.press(.pause)
    run.on(.commandSucceeded(.pause))
    run.on(.commandSucceeded(.pause))
    run.reading(300)
    run.press(.pause)
    #expect(run.sent == [.pause, .pause, .pause])
}

@Test func thePauseEndsWhenTheBeltStops() {
    var run = Run.slowingAfterAPause()
    run.reading(0)
    #expect(run.belt.state == .stopped(since: t0))
    run.reading(160)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.pause, .setSpeed(hundredthsKmh: 170)])
}

@Test func thePauseEndsWhenTheBeltSpeedsUpAgain() {
    var run = Run.slowingAfterAPause()
    run.reading(250)
    #expect(!run.belt.isBeltMoving)
    run.reading(280)
    #expect(run.belt.isBeltMoving)
    run.press(.pause)
    #expect(run.sent == [.pause, .pause])
}

@Test func aPauseFromTheTreadmillsPanelGetsTheSameProtection() {
    var run = Run.moving(at: 400)
    run.on(.treadmillPaused)
    #expect(!run.belt.isBeltMoving)
    run.reading(300)
    run.press(.speedUp(.metric))
    run.press(.speedDown(.metric))
    #expect(run.sent == [])
}

// MARK: Starting and resuming

@Test func plusAfterAResumeStepsFromTheRestartSpeedNotTheClimbingReading() {
    var run = Run.moving(at: 400)
    run.reading(0)
    run.now += 60
    run.press(.resume)
    run.reading(0)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test func plusAfterAStartFromIdleStepsFromTheRestartSpeed() {
    var run = Run()
    run.press(.resume)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test func speedPressesWaitForTheBeltToMoveAfterAStart() {
    var run = Run()
    run.press(.resume)
    run.reading(0)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume])
    #expect(!run.belt.isBeltMoving)
}

@Test func onceTheBeltReachesTheRestartSpeedTheReadingIsTheBasis() {
    var run = Run()
    run.press(.resume)
    run.reading(160)
    #expect(run.belt.state == .moving(.init(speed: 160, target: nil)))
    run.reading(150)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .setSpeed(hundredthsKmh: 160)])
}

@Test func aResumeFromTheTreadmillsPanelCantLowerTheTargetDuringTheClimb() {
    var run = Run.moving(at: 400)
    run.on(.treadmillPaused)
    run.reading(0)
    run.on(.treadmillStarted)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 170)])
}

@Test func theTargetTheTreadmillAnnouncesAfterAStartIsTheRestartSpeed() {
    var run = Run()
    run.press(.resume)
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .setSpeed(hundredthsKmh: 310)])
}

@Test func theRestartSpeedComesFromTheTreadmillProfile() {
    var run = Run(treadmill: TreadmillProfile(speedRange: .mc11, restartSpeed: 100))
    run.on(.treadmillStarted)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 110)])
}

@Test func theMC11RestartsAt1point6() {
    #expect(TreadmillProfile.mc11.restartSpeed == 160)
    #expect(TreadmillProfile.mc11.speedRange == .mc11)
}

@Test func aStartRefusedLongAfterTheBeltStoppedIsReportedAtOnce() {
    var run = Run()
    run.answer = false
    run.press(.resume)
    #expect(run.sent == [.startOrResume])
    #expect(run.startFailedReports == 1)
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.startOrResume])
}

@Test func resumeWhileMovingDoesNothing() {
    var run = Run.moving(at: 400)
    run.press(.resume)
    #expect(run.sent == [])
}

// MARK: Resuming while the belt is still slowing down

@Test func resumeDuringTheSlowdownWaitsForTheBeltToStop() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    #expect(run.sent == [.pause])
    #expect(run.belt.waitingToResume == .untilTheBeltStops)
    run.reading(200)
    run.wait(1)
    run.reading(100)
    #expect(run.sent == [.pause])
    run.reading(0)
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.belt.waitingToResume == nil)
    run.reading(0)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.pause, .startOrResume, .setSpeed(hundredthsKmh: 170)])
}

@Test func aStartRefusedJustAfterTheStopIsTriedAgainUntilTheTreadmillIsReady() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    #expect(run.belt.waitingToResume == .untilTheTreadmillIsReady)
    run.wait(1)
    run.answer = true
    run.wait(1)
    #expect(run.sent == [.pause, .startOrResume, .startOrResume, .startOrResume])
    #expect(run.startFailedReports == 0)
    #expect(run.belt.state == .resuming(.init(target: 160, lastSpeed: nil)))
}

@Test func retriesStopAfterAFewSecondsAndThenTheFailureIsReportedOnce() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    for _ in 0..<20 { run.wait(1) }
    let starts = run.sent.filter { $0 == .startOrResume }.count
    #expect((3...8).contains(starts))
    #expect(run.startFailedReports == 1)
    #expect(run.belt.waitingToResume == nil)
    #expect(run.actions.last == .reportStartFailed)
}

@Test func resumeJustAfterTheBeltStoppedIsTriedAgainIfRefused() {
    var run = Run.slowingAfterAPause()
    run.reading(0)
    run.now += 1
    run.answer = false
    run.press(.resume)
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.startFailedReports == 0)
    run.answer = true
    run.wait(1)
    #expect(run.sent == [.pause, .startOrResume, .startOrResume])
    #expect(run.belt.state == .resuming(.init(target: 160, lastSpeed: nil)))
}

@Test func aResumePressedAfterTheStopShowsNoWaitUnlessTheTreadmillRefuses() {
    var run = Run.slowingAfterAPause()
    run.reading(0)
    run.now += 1
    run.answer = nil
    run.press(.resume)
    #expect(run.belt.waitingToResume == nil)
    run.on(.commandFailed(.startOrResume))
    #expect(run.belt.waitingToResume == .untilTheTreadmillIsReady)
    run.wait(1)
    #expect(run.belt.waitingToResume == .untilTheTreadmillIsReady)
}

@Test func aResumePressedDuringTheSlowdownKeepsShowingTheWaitWhileItsStartIsOnItsWay() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = nil
    run.reading(0)
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.belt.waitingToResume == .untilTheTreadmillIsReady)
}

@Test func pausingAgainWhileWaitingCancelsTheResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.press(.pause)
    #expect(run.belt.waitingToResume == nil)
    run.reading(0)
    for _ in 0..<30 { run.wait(1) }
    #expect(run.sent == [.pause])
    #expect(run.startFailedReports == 0)
}

@Test func pausingAgainWhileRetryingCancelsTheResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    run.press(.pause)
    run.answer = true
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.belt.state == .stopped(since: t0))
    #expect(run.startFailedReports == 0)
}

@Test func aSecondResumePressWhileWaitingAddsNothing() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.press(.resume)
    run.answer = nil
    run.reading(0)
    run.press(.resume)
    run.wait(1)
    run.wait(1)
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func noSecondStartGoesOutWhileTheFirstIsUnanswered() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = nil
    run.reading(0)
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func withoutAReadingAt0TheStartIsTriedOnceTheBeltHasSurelyStopped() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.wait(BeltController.slowdownLimit - 1)
    #expect(run.sent == [.pause])
    run.wait(1)
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func aDisconnectWhileWaitingCancelsTheResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.on(.disconnected)
    run.on(.reading(speedHundredthsKmh: 0))
    for _ in 0..<30 { run.wait(1) }
    #expect(run.sent == [.pause])
    #expect(run.belt.state == .stopped(since: nil))
}

@Test func aResumeFromThePanelWhileWaitingTakesOver() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = nil
    run.reading(0)
    run.on(.treadmillStarted)
    #expect(run.belt.state == .resuming(.init(target: 160, lastSpeed: nil)))
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func theBeltSpeedingUpWhileWaitingEndsTheWait() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.reading(350)
    #expect(run.belt.isBeltMoving)
    #expect(run.belt.waitingToResume == nil)
    run.reading(0)
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause])
}

// MARK: Things that end a waiting resume

@Test func aStopFromTheTreadmillCancelsAWaitingResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.on(.treadmillStopped)
    #expect(run.belt.waitingToResume == nil)
    run.reading(0)
    for _ in 0..<30 { run.wait(1) }
    #expect(run.sent == [.pause])
    #expect(run.startFailedReports == 0)
}

@Test func aStopFromTheTreadmillCancelsARetryingResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    run.on(.treadmillStopped)
    run.answer = true
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.belt.state == .stopped(since: t0))
}

@Test func aStopFromTheTreadmillDuringTheCountdownMeansTheBeltWontStart() {
    var run = Run.slowingAfterAPause()
    run.reading(0)
    run.now += 60
    run.press(.resume)
    #expect(run.belt.isStarting)
    run.on(.treadmillStopped)
    #expect(!run.belt.isStarting)
    #expect(run.belt.state == .stopped(since: t0 + 60))
}

@Test func aStopFromTheTreadmillWhileMovingChangesNothingForTheBelt() {
    var run = Run.moving(at: 400)
    run.on(.treadmillStopped)
    #expect(run.belt.state == .moving(.init(speed: 400, target: nil)))
}

@Test func theMacGoingToSleepCancelsAWaitingResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.on(.macWillSleep)
    #expect(run.belt.waitingToResume == nil)
    run.now += 3600
    run.reading(0)
    for _ in 0..<30 { run.wait(1) }
    #expect(run.sent == [.pause])
}

@Test func theMacGoingToSleepCancelsARetryingResume() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    run.on(.macWillSleep)
    run.answer = true
    for _ in 0..<10 { run.wait(1) }
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func aTickLongAfterTheSlowdownLimitGivesUpInsteadOfStarting() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.wait(BeltController.slowdownLimit + 60)
    #expect(run.sent == [.pause])
    #expect(run.belt.waitingToResume == nil)
    #expect(run.belt.state == .stopped(since: nil))
    run.wait(1)
    #expect(run.sent == [.pause])
}

@Test func aTickJustAfterTheSlowdownLimitStillStarts() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.wait(BeltController.slowdownLimit + 2)
    #expect(run.sent == [.pause, .startOrResume])
}

@Test func aReadingAt0LongAfterTheSlowdownLimitGivesUpInsteadOfStarting() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.now += BeltController.slowdownLimit + 60
    run.reading(0)
    #expect(run.sent == [.pause])
    #expect(run.belt.waitingToResume == nil)
}

@Test func aRetryLongOverdueGivesUpInsteadOfStarting() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = false
    run.reading(0)
    run.answer = true
    run.wait(60)
    #expect(run.sent == [.pause, .startOrResume])
    #expect(run.belt.waitingToResume == nil)
    #expect(run.startFailedReports == 0)
}

// MARK: The first reading after a pause

@Test func aHigherFirstReadingAfterAPauseKeepsThePauseProtection() {
    var run = Run.moving(at: 300)
    run.press(.pause)
    run.reading(310)
    #expect(!run.belt.isBeltMoving)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.pause])
}

@Test func aPauseDuringTheClimbKeepsThePauseProtection() {
    var run = Run()
    run.press(.resume)
    run.reading(60)
    run.press(.pause)
    run.reading(90)
    #expect(!run.belt.isBeltMoving)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .pause])
}

@Test func aHigherFirstReadingAfterAPauseDoesntDropAWaitingResume() {
    var run = Run.moving(at: 300)
    run.press(.pause)
    run.press(.resume)
    run.reading(310)
    #expect(run.belt.waitingToResume == .untilTheBeltStops)
    run.reading(200)
    run.reading(0)
    #expect(run.sent == [.pause, .startOrResume])
}

// MARK: Targets announced before the treadmill says it started

@Test func aTargetAnnouncedJustBeforeStartedIsTheRestartSpeed() {
    var run = Run()
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.now += 2
    run.on(.treadmillStarted)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 310)])
}

@Test func aTargetAnnouncedWhileAStartIsOnItsWayIsTheRestartSpeed() {
    var run = Run()
    run.answer = nil
    run.press(.resume)
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.on(.commandSucceeded(.startOrResume))
    run.answer = true
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.startOrResume, .setSpeed(hundredthsKmh: 310)])
}

@Test func aTargetAnnouncedWhileAResumeWaitsIsTheRestartSpeed() {
    var run = Run.slowingAfterAPause()
    run.press(.resume)
    run.answer = nil
    run.reading(0)
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.on(.treadmillStarted)
    run.answer = true
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.pause, .startOrResume, .setSpeed(hundredthsKmh: 310)])
}

@Test func aTargetAnnouncedLongBeforeTheStartIsNotUsed() {
    var run = Run()
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.now += 60
    run.on(.treadmillStarted)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 170)])
}

@Test(arguments: [BeltController.Event.disconnected, .treadmillStopped, .treadmillPaused, .macWillSleep])
func aTargetAnnouncedBeforeAStopOrPauseIsNotUsed(event: BeltController.Event) {
    var run = Run()
    run.on(.targetAnnounced(hundredthsKmh: 300))
    run.on(event)
    run.on(.treadmillStarted)
    run.reading(60)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 170)])
}

// MARK: "Started" while the belt moves

@Test func startedWhileMovingAtSpeedChangesNothing() {
    var run = Run.moving(at: 400)
    run.on(.targetAnnounced(hundredthsKmh: 450))
    run.on(.treadmillStarted)
    #expect(run.belt.state == .moving(.init(speed: 400, target: 450)))
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 460)])
}

@Test func startedWhileMovingBelowTheRestartSpeedStepsFromTheRestartSpeed() {
    var run = Run.moving(at: 60)
    run.on(.treadmillStarted)
    run.press(.speedUp(.metric))
    #expect(run.sent == [.setSpeed(hundredthsKmh: 170)])
}

// MARK: The countdown after a start

@Test func theBeltIsStartingFromAnAcceptedStartUntilItMoves() {
    var run = Run.slowingAfterAPause()
    run.reading(0)
    run.now += 60
    #expect(!run.belt.isStarting)
    run.press(.resume)
    #expect(run.belt.isStarting)
    run.reading(0)
    #expect(run.belt.isStarting)
    run.reading(60)
    #expect(!run.belt.isStarting)
    #expect(run.belt.isBeltMoving)
}

@Test func aBeltThatStopsAgainAfterAResumeCountsAsStopped() {
    var run = Run()
    run.press(.resume)
    run.reading(60)
    run.now += 5
    run.reading(0)
    #expect(run.belt.state == .stopped(since: t0 + 5))
    #expect(!run.belt.isStarting)
}

@Test func pauseDuringTheCountdownIsSent() {
    var run = Run()
    run.press(.resume)
    run.press(.pause)
    #expect(run.sent == [.startOrResume, .pause])
    #expect(run.belt.state == .stopped(since: t0))
}

// MARK: Only the owner's presses send commands

/// A small random number generator with a fixed seed, so a failing run can be repeated.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

private let presses: [BeltController.Press] = [.speedUp(.metric), .speedDown(.imperial), .pause, .resume]

private let otherEvents: [BeltController.Event] = [
    .reading(speedHundredthsKmh: 0), .reading(speedHundredthsKmh: 60), .reading(speedHundredthsKmh: 160),
    .reading(speedHundredthsKmh: 300), .reading(speedHundredthsKmh: 400),
    .targetAnnounced(hundredthsKmh: 0), .targetAnnounced(hundredthsKmh: 480),
    .treadmillPaused, .treadmillStarted, .treadmillStopped, .macWillSleep, .disconnected, .tick,
    .commandSucceeded(.pause), .commandSucceeded(.startOrResume), .commandSucceeded(.setSpeed(hundredthsKmh: 450)),
    .commandSucceeded(.requestControl),
    .commandFailed(.pause), .commandFailed(.startOrResume), .commandFailed(.setSpeed(hundredthsKmh: 450)),
]

/// Moves the clock on by a second or two, or now and then by a minute, as if the Mac had slept.
private func nextTime(after now: Date, using random: inout SeededGenerator) -> Date {
    if Int.random(in: 0..<50, using: &random) == 0 { return now + 60 }
    return now + Double(Int.random(in: 0...2, using: &random))
}

/// The name of a state, to check which states a random run reached.
private func kind(of state: BeltController.State) -> String {
    switch state {
    case .stopped: "stopped"
    case .moving: "moving"
    case .pausing: "pausing"
    case .resumeRequested: "resumeRequested"
    case .resuming: "resuming"
    }
}

/// Without any press, nothing is sent. The run still reaches every state but `resumeRequested`, which
/// only a press can enter, because the treadmill's own messages and made-up answers move it around.
@Test(arguments: 1...20)
func withoutAnyPressNothingIsEverSent(seed: UInt64) {
    var random = SeededGenerator(state: seed)
    var belt = BeltController()
    var now = t0
    var reached: Set<String> = []
    for _ in 0..<2000 {
        now = nextTime(after: now, using: &random)
        let actions = belt.handle(otherEvents.randomElement(using: &random)!, at: now)
        reached.insert(kind(of: belt.state))
        #expect(!actions.contains { if case .send = $0 { true } else { false } })
    }
    #expect(reached == ["stopped", "moving", "pausing", "resuming"])
}

/// Every command comes from a press, or is a start for a resume the owner pressed for and hasn't
/// called off since. Pressing Pause, a disconnect, a stop from the treadmill or the Mac sleeping calls it off.
@Test(arguments: 1...20)
func commandsComeOnlyFromAPressOrAResumeTheOwnerAskedFor(seed: UInt64) {
    var random = SeededGenerator(state: seed)
    var belt = BeltController()
    var now = t0
    var startsSinceLastResumePress = 0
    var resumeWanted = false
    var reached: Set<String> = []
    for _ in 0..<3000 {
        now = nextTime(after: now, using: &random)
        let isPress = Int.random(in: 0..<5, using: &random) == 0
        let event: BeltController.Event = isPress
            ? .pressed(presses.randomElement(using: &random)!)
            : otherEvents.randomElement(using: &random)!
        switch event {
        case .pressed(.resume): resumeWanted = true
        case .pressed(.pause), .disconnected, .treadmillStopped, .macWillSleep: resumeWanted = false
        default: break
        }
        let before = belt.state
        let actions = belt.handle(event, at: now)
        let sent = actions.filter { if case .send = $0 { true } else { false } }
        reached.insert(kind(of: belt.state))

        if case .resumeRequested = belt.state, !isPress {
            if case .resumeRequested = before {} else {
                Issue.record("\(event) asked to resume without a press, from \(before)")
            }
        }
        if !isPress, !sent.isEmpty {
            guard case .resumeRequested = before else {
                Issue.record("\(event) sent \(sent) from \(before)")
                continue
            }
            #expect(sent == [.send(.startOrResume)])
            if !resumeWanted { Issue.record("\(event) sent a start after the resume was called off, from \(before)") }
        }
        if event == .pressed(.resume) { startsSinceLastResumePress = 0 }
        startsSinceLastResumePress += sent.filter { $0 == .send(.startOrResume) }.count
        #expect(startsSinceLastResumePress <= 10)
    }
    #expect(reached == ["stopped", "moving", "pausing", "resumeRequested", "resuming"])
}
