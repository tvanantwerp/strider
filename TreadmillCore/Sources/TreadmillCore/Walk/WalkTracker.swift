import Foundation

/// Decides where walks start and end, and keeps each walk's totals.
///
/// One walk can span several stretches of belt movement, with pauses between them. A walk ends when:
/// - the treadmill has been disconnected for 2 minutes of awake Mac time,
/// - its counters go lower than before, because it started a new session,
/// - it says it was stopped or reset, once the belt is still (a pause doesn't count), or
/// - the belt has been still for 30 minutes of awake Mac time while the treadmill is connected.
///
/// The MC11 sends nothing while paused, even to an app that has just connected. So a connected
/// treadmill that is silent counts as one whose belt is still, and silence alone never ends a
/// walk any sooner than that.
public struct WalkTracker: Sendable {
    /// Everything the tracker knows. Save it to resume a walk after relaunch.
    public var state: WalkTrackerState

    /// How long a heart rate or cadence reading counts as current.
    static let freshFor: TimeInterval = 5
    /// Longest gap between two treadmill readings whose step increase may count toward the overlap.
    static let maxOverlapGap: TimeInterval = 5
    /// Awake seconds of treadmill disconnection that end a walk.
    static let disconnectTimeout: TimeInterval = 120
    /// Awake seconds the belt can stay still, with the treadmill connected, before the walk ends.
    ///
    /// 30 minutes is a first guess, long enough for a short break but short enough that a lunch
    /// break isn't counted as part of the morning's walk.
    static let idleTimeout: TimeInterval = 30 * 60
    /// The longest wait, after the treadmill says it stopped, for a reading that shows the belt still.
    static let stoppingTimeout: TimeInterval = 15

    public init(state: WalkTrackerState = .init()) {
        self.state = state
    }

    /// True while a walk is in progress, including while the belt is paused.
    public var isActive: Bool { state.walk != nil }

    /// Totals for the walk in progress, or nil when there is none.
    public var totals: WalkTotals? { state.walk.map(Self.totals(of:)) }

    /// True when the most recent treadmill reading had a speed above zero.
    public var isBeltMoving: Bool { (state.lastSpeedHundredthsKmh ?? 0) > 0 }

    /// Handles a treadmill reading, returning any walk that ended, any walk that
    /// started, and a sample for the active walk, in that order.
    ///
    /// Counters lower than before end the walk, whether or not the treadmill disconnected,
    /// because the treadmill has started a new session.
    public mutating func ingest(_ reading: TreadmillReading, at now: Date) -> [WalkEvent] {
        var events: [WalkEvent] = []
        let reconnected = state.treadmillIsDisconnected
        let beltWasMoving = isBeltMoving
        let beltIsStill = reading.speedHundredthsKmh == 0
        state.treadmillIsDisconnected = false
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = nil
        state.lastSpeedHundredthsKmh = reading.speedHundredthsKmh
        if !beltIsStill {
            state.beltStillClock = nil
        } else if state.beltStillClock == nil {
            state.beltStillClock = AwakeClock(startingAt: now, macIsAsleep: state.macIsAsleep)
        }

        if var walk = state.walk {
            let incoming = Self.counters(from: reading, carryingSteps: walk.current.steps)
            if incoming.isBelow(walk.current) {
                events.append(.ended(Self.totals(of: walk)))
                state.walk = nil
            } else {
                let gap = now.timeIntervalSince(walk.lastReadingAt)
                if !reconnected, (0...Self.maxOverlapGap).contains(gap), beltWasMoving, freshCadence(at: now) != nil {
                    walk.overlapTreadmillSteps += max(0, incoming.steps - walk.current.steps)
                }
                walk.current = incoming
                walk.lastReadingAt = now
                state.walk = walk
            }
        }

        if state.stopRequestedAt != nil, beltIsStill {
            state.stopRequestedAt = nil
            return events + endWalkKeepingCounters()
        }
        if state.walk == nil {
            guard state.stopRequestedAt == nil, let startedAt = startWalk(with: reading, at: now) else { return events }
            events.append(.started(at: startedAt))
        }

        events.append(.sample(recordSample(reading, at: now)))
        return events
    }

    /// Handles the treadmill saying it was stopped by the user or reset. Don't call it for a pause.
    ///
    /// The walk ends once the belt is still: at once if it already is, otherwise at the first
    /// reading that shows it still, or 15 seconds after the message if none comes. Readings while
    /// the belt slows down still count toward the walk, and none of them can start a new one.
    public mutating func treadmillStopped(at now: Date) -> [WalkEvent] {
        guard isBeltMoving else {
            state.stopRequestedAt = nil
            return endWalkKeepingCounters()
        }
        if state.stopRequestedAt == nil {
            state.stopRequestedAt = now
        }
        return []
    }

    /// Stops the disconnect timeout, and counts the belt as still until a reading says otherwise.
    ///
    /// A paused MC11 sends nothing, even to an app that has just connected, so silence from a
    /// connected treadmill means the belt isn't moving.
    public mutating func treadmillConnected(at now: Date) {
        state.treadmillIsDisconnected = false
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = nil
        if !isBeltMoving, state.beltStillClock == nil {
            state.beltStillClock = AwakeClock(startingAt: now, macIsAsleep: state.macIsAsleep)
        }
    }

    /// Records the latest heart rate from the strap.
    public mutating func ingestHeartRate(_ bpm: Int, at now: Date) {
        state.lastHeartRate = TimedValue(value: bpm, at: now)
    }

    /// Records the latest cadence from the strap and, during a walk, adds it to the strap's step count.
    public mutating func ingestCadence(_ perMinute: Int, at now: Date) {
        state.lastCadence = TimedValue(value: perMinute, at: now)
        // `isBeltMoving` is false while the treadmill is disconnected. Its steps can't count
        // toward the overlap then, so the strap's steps mustn't either.
        let beltMoving = isBeltMoving
        state.walk?.strapSteps.add(cadencePerMinute: perMinute, at: now, beltMoving: beltMoving)
    }

    /// Forgets the strap's last values so nothing from before the disconnect is counted.
    public mutating func strapDisconnected(at now: Date) {
        state.lastHeartRate = nil
        state.lastCadence = nil
        state.walk?.strapSteps.strapDisconnected()
    }

    /// Starts counting toward the timeout and forgets the belt's speed until the next reading.
    /// Calling it again while already disconnected doesn't restart the count.
    ///
    /// Time the belt was still before the disconnect is forgotten, so after reconnecting
    /// the belt needs another 30 minutes still to end the walk.
    public mutating func treadmillDisconnected(at now: Date) {
        state.lastSpeedHundredthsKmh = nil
        state.beltStillClock = nil
        guard !state.treadmillIsDisconnected else { return }
        state.treadmillIsDisconnected = true
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = state.macIsAsleep ? nil : now
    }

    /// Stops the timeout clocks while the Mac sleeps.
    public mutating func macWillSleep(at now: Date) {
        guard !state.macIsAsleep else { return }
        state.macIsAsleep = true
        state.beltStillClock?.pause(at: now)
        if let since = state.disconnectedAwakeSince {
            state.disconnectedAwakeSeconds += max(0, now.timeIntervalSince(since))
            state.disconnectedAwakeSince = nil
        }
    }

    /// Restarts the timeout clocks that were running before the Mac slept.
    public mutating func macDidWake(at now: Date) {
        guard state.macIsAsleep else { return }
        state.macIsAsleep = false
        state.beltStillClock?.resume(at: now)
        if state.treadmillIsDisconnected {
            state.disconnectedAwakeSince = now
        }
    }

    /// Call once on a tracker restored from saved state after the app relaunches.
    ///
    /// Both links are down at that point and the Mac is awake. Awake seconds counted
    /// toward the timeout before the save are kept, but nothing from before `now` is
    /// added, since the app wasn't running then. Time the belt was still before the save is forgotten.
    public mutating func restoredAfterRelaunch(at now: Date) {
        state.macIsAsleep = false
        state.beltStillClock = nil
        if !state.treadmillIsDisconnected {
            state.treadmillIsDisconnected = true
            state.disconnectedAwakeSeconds = 0
        }
        state.disconnectedAwakeSince = now
        state.lastSpeedHundredthsKmh = nil
        strapDisconnected(at: now)
    }

    /// Ends the walk when a clock runs out: 15 seconds after a stop with the belt never seen still,
    /// 30 awake minutes with the belt still while connected, or 2 awake minutes disconnected.
    ///
    /// Each tick also adds the disconnected awake time so far into the saved state, so a saved
    /// state knows how much of the timeout had passed.
    public mutating func tick(now: Date) -> [WalkEvent] {
        if let stopAt = state.stopRequestedAt, now.timeIntervalSince(stopAt) >= Self.stoppingTimeout {
            state.stopRequestedAt = nil
            return endWalkKeepingCounters()
        }
        if state.walk != nil, let clock = state.beltStillClock, clock.seconds(at: now) >= Self.idleTimeout {
            state.beltStillClock = nil
            return endWalkKeepingCounters()
        }
        guard state.treadmillIsDisconnected else { return [] }
        if let since = state.disconnectedAwakeSince, now > since {
            state.disconnectedAwakeSeconds += now.timeIntervalSince(since)
            state.disconnectedAwakeSince = now
        }
        guard state.walk != nil, state.disconnectedAwakeSeconds >= Self.disconnectTimeout else { return [] }
        state.lastSpeedHundredthsKmh = nil
        return endWalkKeepingCounters()
    }

    /// Ends the walk in progress, if there is one.
    ///
    /// Its counters are kept, so that if the treadmill's session carries on, the next walk counts only what's new.
    private mutating func endWalkKeepingCounters() -> [WalkEvent] {
        guard let walk = state.walk else { return [] }
        state.walk = nil
        state.timedOutCounters = walk.current
        return [.ended(Self.totals(of: walk))]
    }

    /// Starts a walk from a reading if the reading shows any walking, returning its start time.
    ///
    /// If the last walk ended without the counters going lower (after a disconnect, a stop or a
    /// long time still) and this reading's counters are all at or above where that walk left off,
    /// the treadmill session carried on, so only the difference counts toward the new walk.
    private mutating func startWalk(with reading: TreadmillReading, at now: Date) -> Date? {
        var baseline = Counters()
        if let previous = state.timedOutCounters {
            let incoming = Self.counters(from: reading, carryingSteps: previous.steps)
            if incoming.isAtOrAbove(previous) {
                baseline = previous
            } else {
                state.timedOutCounters = nil
            }
        }
        let current = Self.counters(from: reading, carryingSteps: baseline.steps)
        guard reading.speedHundredthsKmh > 0 || current.distanceMeters > baseline.distanceMeters else { return nil }
        state.timedOutCounters = nil
        let startedAt = now - TimeInterval(current.elapsedSeconds - baseline.elapsedSeconds)
        state.walk = ActiveWalk(
            startedAt: startedAt,
            completed: Counters() - baseline,
            current: current,
            lastReadingAt: now
        )
        return startedAt
    }

    /// Builds the sample for a reading and adds its heart rate to the walk's averages if the belt is moving.
    private mutating func recordSample(_ reading: TreadmillReading, at now: Date) -> WalkSample {
        let heartRate = Self.fresh(state.lastHeartRate, at: now)
        if let heartRate, reading.speedHundredthsKmh > 0, var walk = state.walk {
            walk.heartRateSum += heartRate
            walk.heartRateCount += 1
            walk.maxHeartRate = max(walk.maxHeartRate ?? heartRate, heartRate)
            state.walk = walk
        }
        let walkTotal = state.walk.map { $0.completed + $0.current } ?? Counters()
        return WalkSample(
            at: now,
            speedHundredthsKmh: reading.speedHundredthsKmh,
            distanceMeters: walkTotal.distanceMeters,
            treadmillSteps: walkTotal.steps,
            heartRate: heartRate,
            cadence: freshCadence(at: now)
        )
    }

    private func freshCadence(at now: Date) -> Int? {
        Self.fresh(state.lastCadence, at: now)
    }

    /// The value if it arrived within the last 5 seconds, otherwise nil.
    private static func fresh(_ timed: TimedValue?, at now: Date) -> Int? {
        guard let timed, (0...freshFor).contains(now.timeIntervalSince(timed.at)) else { return nil }
        return timed.value
    }

    /// The reading's counters. When the reading has no step count, `carryingSteps` is used instead.
    private static func counters(from reading: TreadmillReading, carryingSteps: Int) -> Counters {
        Counters(
            distanceMeters: reading.distanceMeters,
            elapsedSeconds: reading.elapsedSeconds,
            kilocalories: reading.kilocalories,
            steps: reading.steps ?? carryingSteps
        )
    }

    private static func totals(of walk: ActiveWalk) -> WalkTotals {
        let sum = walk.completed + walk.current
        let averageHeartRate = walk.heartRateCount > 0
            ? Int((Double(walk.heartRateSum) / Double(walk.heartRateCount)).rounded())
            : nil
        return WalkTotals(
            startedAt: walk.startedAt,
            distanceMeters: sum.distanceMeters,
            movingSeconds: sum.elapsedSeconds,
            kilocalories: sum.kilocalories,
            steps: StepReconciler.reconcile(
                treadmillTotal: sum.steps,
                overlapTreadmill: walk.overlapTreadmillSteps,
                overlapStrap: walk.strapSteps.steps
            ),
            averageHeartRate: averageHeartRate,
            maxHeartRate: walk.maxHeartRate
        )
    }
}
