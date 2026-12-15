import Foundation

/// What the belt controller knows about the treadmill it drives.
public struct TreadmillProfile: Equatable, Sendable {
    /// The speeds the treadmill accepts.
    public var speedRange: SpeedRange
    /// The speed the belt heads for after a start or resume, in 0.01 km/h, when the treadmill
    /// doesn't announce one. Speed presses step from it while the belt climbs.
    public var restartSpeed: Int

    public init(speedRange: SpeedRange, restartSpeed: Int) {
        self.speedRange = speedRange
        self.restartSpeed = restartSpeed
    }

    /// The WalkingPad MC11: 1.0 to 12.0 km/h, and it always restarts at 1.6 km/h, whatever the speed
    /// before. It doesn't announce that target. See check 4 in docs/hardware-notes.md.
    public static let mc11 = TreadmillProfile(speedRange: .mc11, restartSpeed: 160)
}

/// Decides what the treadmill's belt is doing and which commands the owner's presses send.
///
/// It is a state machine: each event moves it from one `State` to the next and may ask for actions.
/// Every pairing of state and event is handled in `transition(from:on:at:treadmill:)`.
///
/// The belt never does anything the owner didn't ask for. A command comes only from an owner's press,
/// or from a resume the owner pressed for that is still waiting for the treadmill to be ready
/// (`State.resumeRequested`). Nothing else ever enters that state, and pressing Pause, a disconnect,
/// or the belt moving again ends it.
///
/// It knows nothing about walks. Whether a still belt counts as paused or idle is up to `WalkTracker`.
public struct BeltController: Sendable {
    /// What the belt is doing.
    public enum State: Equatable, Sendable {
        /// The belt is still, or nothing has been heard since the treadmill connected.
        /// `since` is when the belt was seen to stop, or nil when that isn't known.
        case stopped(since: Date?)
        /// The belt is moving and nobody has paused it.
        case moving(Moving)
        /// A pause was accepted, or the treadmill said it was paused from its panel, and the belt is
        /// slowing down. Its readings stay above 0 for several seconds, but speed presses do nothing.
        /// `lastSpeed` is the speed in the latest reading, if any, to notice the belt speeding up again.
        case pausing(lastSpeed: Int?)
        /// The owner pressed Resume while the belt was slowing down, or just after it stopped,
        /// and the treadmill hasn't accepted a start yet.
        case resumeRequested(ResumeRequest)
        /// The treadmill accepted a start or said it started, and the belt is heading for its restart speed.
        case resuming(Resuming)
    }

    /// A belt that is moving.
    public struct Moving: Equatable, Sendable {
        /// The speed in the latest reading. Always above 0.
        public var speed: Int
        /// The speed the belt is heading for: the newer of the last target the treadmill announced
        /// and the last one it accepted from the Mac. Nil when neither is known.
        public var target: Int?
    }

    /// A belt heading for its restart speed after a start or resume.
    public struct Resuming: Equatable, Sendable {
        /// The restart speed: the target the treadmill announced, or else the profile's `restartSpeed`.
        public var target: Int
        /// The speed in the latest reading since the start, or nil if none has arrived.
        public var lastSpeed: Int?
    }

    /// A resume the owner asked for that hasn't been accepted yet.
    ///
    /// The MC11 refuses to start while the belt slows down after a pause, and for a moment after it stops.
    /// So the start waits for a reading at 0, and a refused start is tried again for a few seconds.
    public struct ResumeRequest: Equatable, Sendable {
        /// When the owner pressed Resume.
        public var pressedAt: Date
        /// Whether the belt is still slowing down or has stopped.
        public var belt: BeltWait
        /// True while a start is on its way to the treadmill and its answer hasn't come back.
        public var isSending: Bool
        /// When to try again after the treadmill refused a start, or nil when not waiting to try again.
        public var retryAt: Date?
        /// True when the screens should say the resume is waiting: it was pressed while the belt was
        /// slowing down, or the treadmill has refused a start. Otherwise the first start is usually
        /// accepted a moment later, and saying so would only flicker.
        public var showsWait: Bool
    }

    /// Where the belt is while a resume waits.
    public enum BeltWait: Equatable, Sendable {
        /// Still slowing down. `lastSpeed` is the speed in the latest reading, if any.
        case slowing(lastSpeed: Int?)
        /// Stopped at `at`, or assumed stopped then because no reading at 0 came in time.
        case stopped(at: Date)
    }

    /// What a waiting resume is waiting for, for the panel to explain.
    public enum ResumeWait: Equatable, Sendable {
        case untilTheBeltStops
        case untilTheTreadmillIsReady
    }

    /// Something the owner pressed: a button in the panel or a keyboard shortcut.
    public enum Press: Equatable, Sendable {
        case speedUp(UnitSystem)
        case speedDown(UnitSystem)
        case pause
        /// Start or resume. The treadmill uses the same command for both.
        case resume
    }

    /// Something that happened.
    public enum Event: Equatable, Sendable {
        case pressed(Press)
        /// A reading arrived with the belt's current speed.
        case reading(speedHundredthsKmh: Int)
        /// The treadmill announced the speed the belt is heading for (Machine Status `05`).
        case targetAnnounced(hundredthsKmh: Int)
        /// The treadmill said it was paused, from the Mac or its panel (Machine Status `02 02`).
        case treadmillPaused
        /// The treadmill said the belt started, from the Mac or its panel (Machine Status `04`).
        case treadmillStarted
        /// The treadmill accepted a command the controller asked for.
        case commandSucceeded(ControlCommand)
        /// A command the controller asked for was refused, timed out, or couldn't be sent.
        case commandFailed(ControlCommand)
        case disconnected
        /// A second or so has passed. The app sends one every second.
        case tick
    }

    /// Something the controller asks the app to do.
    public enum Action: Equatable, Sendable {
        /// Send this command, then report back with `commandSucceeded` or `commandFailed`.
        case send(ControlCommand)
        /// Tell the owner the treadmill wouldn't start the belt. It won't be asked again until the owner presses again.
        case reportStartFailed
    }

    /// How long after the belt stops a refused start is put down to the treadmill not being ready yet,
    /// and tried again. The MC11 needs about a second or two.
    public static let readyWait: TimeInterval = 6
    /// How long to wait before trying a refused start again.
    public static let retryInterval: TimeInterval = 1
    /// The longest a resume waits for a reading at 0 before trying to start anyway, in case it got lost.
    public static let slowdownLimit: TimeInterval = 20

    public private(set) var state: State
    public let treadmill: TreadmillProfile

    public init(treadmill: TreadmillProfile = .mc11, state: State = .stopped(since: nil)) {
        self.treadmill = treadmill
        self.state = state
    }

    /// True when the belt is moving and nobody has paused it, so speed presses work.
    public var isBeltMoving: Bool {
        switch state {
        case .moving: true
        case .resuming(let resuming): (resuming.lastSpeed ?? 0) > 0
        case .stopped, .pausing, .resumeRequested: false
        }
    }

    /// What a resume the owner asked for is waiting for, for the screens to show, or nil when there is nothing to show.
    public var waitingToResume: ResumeWait? {
        guard case .resumeRequested(let request) = state, request.showsWait else { return nil }
        switch request.belt {
        case .slowing: return .untilTheBeltStops
        case .stopped: return .untilTheTreadmillIsReady
        }
    }

    /// Moves to the next state and returns what to do.
    public mutating func handle(_ event: Event, at now: Date) -> [Action] {
        let (next, actions) = Self.transition(from: state, on: event, at: now, treadmill: treadmill)
        state = next
        return actions
    }

    /// The next state after `event`, and what to do.
    public static func transition(
        from state: State, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        switch state {
        case .stopped(let since): fromStopped(since: since, on: event, at: now, treadmill: treadmill)
        case .moving(let moving): fromMoving(moving, on: event, at: now, treadmill: treadmill)
        case .pausing(let lastSpeed): fromPausing(lastSpeed: lastSpeed, on: event, at: now, treadmill: treadmill)
        case .resumeRequested(let request): fromResumeRequested(request, on: event, at: now, treadmill: treadmill)
        case .resuming(let resuming): fromResuming(resuming, on: event, at: now, treadmill: treadmill)
        }
    }

    // MARK: Each state

    private static func fromStopped(
        since: Date?, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        let state = State.stopped(since: since)
        switch event {
        case .pressed(.speedUp), .pressed(.speedDown):
            return (state, [])
        case .pressed(.pause):
            return (state, [.send(.pause)])
        case .pressed(.resume):
            // Just after a stop the treadmill may not be ready, so a refusal then is tried again.
            if let since, now < since + readyWait {
                let request = ResumeRequest(
                    pressedAt: now, belt: .stopped(at: since), isSending: true, retryAt: nil, showsWait: false)
                return (.resumeRequested(request), [.send(.startOrResume)])
            }
            return (state, [.send(.startOrResume)])
        case .reading(let speed):
            return speed > 0 ? (.moving(Moving(speed: speed, target: nil)), []) : (state, [])
        case .targetAnnounced, .treadmillPaused, .tick:
            return (state, [])
        case .treadmillStarted, .commandSucceeded(.startOrResume):
            return (.resuming(Resuming(target: treadmill.restartSpeed, lastSpeed: nil)), [])
        case .commandSucceeded:
            return (state, [])
        case .commandFailed(let command):
            return (state, command == .startOrResume ? [.reportStartFailed] : [])
        case .disconnected:
            return (.stopped(since: nil), [])
        }
    }

    private static func fromMoving(
        _ moving: Moving, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        let state = State.moving(moving)
        switch event {
        case .pressed(.speedUp(let units)):
            return (state, step(from: moving.target ?? moving.speed, up: true, units: units, treadmill: treadmill))
        case .pressed(.speedDown(let units)):
            return (state, step(from: moving.target ?? moving.speed, up: false, units: units, treadmill: treadmill))
        case .pressed(.pause):
            return (state, [.send(.pause)])
        case .pressed(.resume):
            return (state, [])
        case .reading(let speed):
            return speed > 0 ? (.moving(Moving(speed: speed, target: moving.target)), []) : (.stopped(since: now), [])
        case .targetAnnounced(let target):
            return (.moving(Moving(speed: moving.speed, target: target > 0 ? target : nil)), [])
        case .treadmillPaused, .commandSucceeded(.pause):
            return (.pausing(lastSpeed: moving.speed), [])
        case .treadmillStarted:
            return (.resuming(Resuming(target: treadmill.restartSpeed, lastSpeed: moving.speed)), [])
        case .commandSucceeded(.setSpeed(let target)):
            // The MC11 doesn't seem to announce targets the Mac sets, so this is the only news of it.
            return (.moving(Moving(speed: moving.speed, target: target)), [])
        case .commandSucceeded(.startOrResume), .commandSucceeded(.requestControl):
            // A start the belt was already moving for changes nothing, so the target stays.
            return (state, [])
        case .commandFailed(let command):
            return (state, command == .startOrResume ? [.reportStartFailed] : [])
        case .disconnected:
            return (.stopped(since: nil), [])
        case .tick:
            return (state, [])
        }
    }

    private static func fromPausing(
        lastSpeed: Int?, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        let state = State.pausing(lastSpeed: lastSpeed)
        switch event {
        case .pressed(.speedUp), .pressed(.speedDown):
            return (state, [])
        case .pressed(.pause):
            return (state, [.send(.pause)])
        case .pressed(.resume):
            let request = ResumeRequest(
                pressedAt: now, belt: .slowing(lastSpeed: lastSpeed), isSending: false, retryAt: nil, showsWait: true)
            return (.resumeRequested(request), [])
        case .reading(let speed):
            if speed == 0 { return (.stopped(since: now), []) }
            // Speeding up again means someone resumed the belt from the treadmill's panel.
            if let lastSpeed, speed > lastSpeed { return (.moving(Moving(speed: speed, target: nil)), []) }
            return (.pausing(lastSpeed: speed), [])
        case .targetAnnounced, .treadmillPaused, .tick:
            return (state, [])
        case .treadmillStarted, .commandSucceeded(.startOrResume):
            return (.resuming(Resuming(target: treadmill.restartSpeed, lastSpeed: lastSpeed)), [])
        case .commandSucceeded:
            return (state, [])
        case .commandFailed(let command):
            return (state, command == .startOrResume ? [.reportStartFailed] : [])
        case .disconnected:
            return (.stopped(since: nil), [])
        }
    }

    private static func fromResumeRequested(
        _ request: ResumeRequest, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        let state = State.resumeRequested(request)
        switch event {
        case .pressed(.speedUp), .pressed(.speedDown), .pressed(.resume):
            return (state, [])
        case .pressed(.pause):
            // The belt is already pausing or paused, so cancelling the resume is all there is to do.
            switch request.belt {
            case .slowing(let lastSpeed): return (.pausing(lastSpeed: lastSpeed), [])
            case .stopped(let at): return (.stopped(since: at), [])
            }
        case .reading(let speed):
            switch request.belt {
            case .slowing(let lastSpeed):
                if speed == 0 {
                    var next = request
                    next.belt = .stopped(at: now)
                    return trySending(next)
                }
                if let lastSpeed, speed > lastSpeed { return (.moving(Moving(speed: speed, target: nil)), []) }
                var next = request
                next.belt = .slowing(lastSpeed: speed)
                return (.resumeRequested(next), [])
            case .stopped:
                return speed > 0 ? (.moving(Moving(speed: speed, target: nil)), []) : (state, [])
            }
        case .targetAnnounced, .treadmillPaused:
            return (state, [])
        case .treadmillStarted, .commandSucceeded(.startOrResume):
            return (.resuming(Resuming(target: treadmill.restartSpeed, lastSpeed: nil)), [])
        case .commandSucceeded:
            return (state, [])
        case .commandFailed(.startOrResume):
            var next = request
            next.isSending = false
            next.showsWait = true
            switch request.belt {
            case .stopped(let at) where now < at + readyWait:
                next.retryAt = now + retryInterval
                return (.resumeRequested(next), [])
            case .stopped(let at):
                return (.stopped(since: at), [.reportStartFailed])
            case .slowing(let lastSpeed):
                return (.pausing(lastSpeed: lastSpeed), [.reportStartFailed])
            }
        case .commandFailed:
            return (state, [])
        case .disconnected:
            return (.stopped(since: nil), [])
        case .tick:
            guard !request.isSending else { return (state, []) }
            var next = request
            if case .slowing = request.belt, now >= request.pressedAt + slowdownLimit {
                next.belt = .stopped(at: now)
                return trySending(next)
            }
            if let retryAt = request.retryAt, now >= retryAt {
                next.retryAt = nil
                return trySending(next)
            }
            return (state, [])
        }
    }

    private static func fromResuming(
        _ resuming: Resuming, on event: Event, at now: Date, treadmill: TreadmillProfile
    ) -> (State, [Action]) {
        let state = State.resuming(resuming)
        let beltMoves = (resuming.lastSpeed ?? 0) > 0
        switch event {
        case .pressed(.speedUp(let units)):
            return (state, beltMoves ? step(from: resuming.target, up: true, units: units, treadmill: treadmill) : [])
        case .pressed(.speedDown(let units)):
            return (state, beltMoves ? step(from: resuming.target, up: false, units: units, treadmill: treadmill) : [])
        case .pressed(.pause):
            return (state, [.send(.pause)])
        case .pressed(.resume):
            return (state, beltMoves ? [] : [.send(.startOrResume)])
        case .reading(let speed):
            if speed >= resuming.target { return (.moving(Moving(speed: speed, target: nil)), []) }
            return (.resuming(Resuming(target: resuming.target, lastSpeed: speed)), [])
        case .targetAnnounced(let target):
            return target > 0 ? (.resuming(Resuming(target: target, lastSpeed: resuming.lastSpeed)), []) : (state, [])
        case .treadmillPaused, .commandSucceeded(.pause):
            if let lastSpeed = resuming.lastSpeed, lastSpeed > 0 { return (.pausing(lastSpeed: lastSpeed), []) }
            return (.stopped(since: now), [])
        case .commandSucceeded(.setSpeed(let target)):
            if let lastSpeed = resuming.lastSpeed, lastSpeed > 0 {
                return (.moving(Moving(speed: lastSpeed, target: target)), [])
            }
            return (.resuming(Resuming(target: target, lastSpeed: resuming.lastSpeed)), [])
        case .treadmillStarted, .commandSucceeded(.startOrResume), .commandSucceeded(.requestControl), .tick:
            return (state, [])
        case .commandFailed(let command):
            return (state, command == .startOrResume ? [.reportStartFailed] : [])
        case .disconnected:
            return (.stopped(since: nil), [])
        }
    }

    // MARK: Helpers

    /// Sends a start for the waiting resume, unless one is already on its way.
    private static func trySending(_ request: ResumeRequest) -> (State, [Action]) {
        guard !request.isSending else { return (.resumeRequested(request), []) }
        var next = request
        next.isSending = true
        return (.resumeRequested(next), [.send(.startOrResume)])
    }

    /// The command for one speed press from `basis`, or none when the speed wouldn't change.
    private static func step(from basis: Int, up: Bool, units: UnitSystem, treadmill: TreadmillProfile) -> [Action] {
        let target = SpeedStepper.next(from: basis, up: up, units: units, range: treadmill.speedRange)
        return target == basis ? [] : [.send(.setSpeed(hundredthsKmh: target))]
    }
}
