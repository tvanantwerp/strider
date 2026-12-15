import Foundation

/// Decides where walks start and end, and keeps each walk's totals.
///
/// One walk can span several stretches of belt movement, with pauses of any length between them.
/// The treadmill decides when a walk is over. A walk ends only when:
/// - the treadmill has been disconnected for 2 minutes of awake Mac time,
/// - its counters go lower than before, because it started a new session, or
/// - it says it was stopped or reset, once the belt is still (a pause doesn't count), or
/// - the owner chooses a different treadmill.
///
/// The MC11 sends nothing while paused, even to an app that has just connected, so silence from
/// a connected treadmill never ends a walk.
public struct WalkTracker: Sendable {
    /// Everything the tracker knows. Save it to resume a walk after relaunch.
    public var state: WalkTrackerState

    /// How long a heart rate or cadence reading counts as current.
    static let freshFor: TimeInterval = 5
    /// Longest gap between two treadmill readings whose step increase may count toward the overlap.
    static let maxOverlapGap: TimeInterval = 5
    /// Awake seconds of treadmill disconnection that end a walk.
    static let disconnectTimeout: TimeInterval = 120
    /// The longest wait, after the treadmill says it stopped, for a reading that shows the belt still.
    static let stoppingTimeout: TimeInterval = 15
    /// How long the app can go without hearing a treadmill session before a new walk on it counts in
    /// full, rather than only what's new since the last walk.
    ///
    /// A treadmill session carries on past the end of a walk only when the Mac lost touch with a
    /// treadmill that kept running, or when a treadmill keeps its counters after a stop. Out of touch
    /// for longer than this, a reading that is higher than where the last walk left off is more
    /// likely a new session that the app only heard partway through, and it counts in full.
    static let carryOverWindow: TimeInterval = 60 * 60
    /// How often readings between walks that show the same session bring `SessionCarryOver.lastHeardAt`
    /// up to date. Not every reading, so the app doesn't save it every second.
    static let carryOverRefreshInterval: TimeInterval = 5 * 60

    public init(state: WalkTrackerState = .init()) {
        self.state = state
    }

    /// True while a walk is in progress, including while the belt is paused.
    public var isActive: Bool { state.walk != nil }

    /// Totals for the walk in progress, or nil when there is none.
    public var totals: WalkTotals? { state.walk.map(Self.totals(of:)) }

    /// Where the last walk left off, if a walk that starts soon on the same treadmill may count only
    /// what's new. Nil once a walk starts. Save it to keep it across a relaunch.
    public var carryOver: SessionCarryOver? {
        get { state.carryOver }
        set { state.carryOver = newValue }
    }

    /// The treadmill that connected most recently, if the app said which. A walk in progress is on this treadmill.
    public var treadmillID: UUID? { state.treadmillID }

    /// True when the most recent treadmill reading had a speed above zero.
    public var isBeltMoving: Bool { (state.lastSpeedHundredthsKmh ?? 0) > 0 }

    /// Handles a treadmill reading, returning any walk that ended, any walk that
    /// started, and a sample for the active walk, in that order.
    ///
    /// Counters lower than before end the walk, because the treadmill has started a new session.
    /// While the treadmill stays connected, it takes two such readings in a row: a single one is
    /// ignored, because a garbled or partial packet reads as zeros. Straight after a reconnect, or
    /// after the treadmill said it stopped, one is enough, since a new session is expected then.
    public mutating func ingest(_ reading: TreadmillReading, at now: Date) -> [WalkEvent] {
        var events: [WalkEvent] = []
        let reconnected = state.treadmillIsDisconnected || state.noReadingSinceDisconnect == true
        let beltWasMoving = isBeltMoving
        let beltIsStill = reading.speedHundredthsKmh == 0
        state.treadmillIsDisconnected = false
        state.noReadingSinceDisconnect = nil
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = nil

        if var walk = state.walk {
            let incoming = Self.counters(from: reading, carryingSteps: walk.current.steps)
            if incoming.isBelow(walk.current) {
                if !reconnected, state.stopRequestedAt == nil, state.pendingCounterDrop != true {
                    state.pendingCounterDrop = true
                    return events
                }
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
        state.pendingCounterDrop = nil
        state.lastSpeedHundredthsKmh = reading.speedHundredthsKmh

        if state.stopRequestedAt != nil, beltIsStill {
            state.stopRequestedAt = nil
            return events + endWalkKeepingCounters(at: now)
        }
        if state.walk == nil {
            guard state.stopRequestedAt == nil, let startedAt = startWalk(with: reading, at: now) else { return events }
            events.append(.started(at: startedAt))
        }
        if reading.steps != nil {
            state.walk?.treadmillSentSteps = true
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
            return endWalkKeepingCounters(at: now)
        }
        if state.stopRequestedAt == nil {
            state.stopRequestedAt = now
        }
        return []
    }

    /// Ends the walk in progress, with its own totals, because the owner chose a different treadmill.
    ///
    /// Call it before the new treadmill connects. Without it, the new treadmill's first reading
    /// would look like the old one reconnecting, and if its counters were higher, both treadmills'
    /// sessions would be saved as one walk. Where the walk left off is kept for the old treadmill
    /// only, so it is never applied to the new one. A stop the old treadmill announced is dropped,
    /// so it can't hold back a walk on the new one.
    public mutating func treadmillChanged(at now: Date) -> [WalkEvent] {
        state.stopRequestedAt = nil
        return endWalkKeepingCounters(at: now)
    }

    /// Remembers which treadmill connected, and stops the disconnect timeout, so the walk carries on
    /// however long the treadmill stays silent.
    ///
    /// Call it only once the treadmill's readings are on their way. A paused MC11 sends nothing,
    /// even to an app that has just connected. The first reading after this is still treated as
    /// the first since the disconnect.
    public mutating func treadmillConnected(id: UUID? = nil, at now: Date) {
        state.treadmillID = id
        guard state.treadmillIsDisconnected else { return }
        state.treadmillIsDisconnected = false
        state.noReadingSinceDisconnect = true
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = nil
    }

    /// Records the latest heart rate from the strap.
    public mutating func ingestHeartRate(_ bpm: Int, at now: Date) {
        state.lastHeartRate = TimedValue(value: bpm, at: now)
    }

    /// Records the latest cadence from the strap and, during a walk, adds it to the strap's step count.
    public mutating func ingestCadence(_ perMinute: Int, at now: Date) {
        state.lastCadence = TimedValue(value: perMinute, at: now)
        state.walk?.strapSentCadence = true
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
    public mutating func treadmillDisconnected(at now: Date) {
        state.lastSpeedHundredthsKmh = nil
        guard !state.treadmillIsDisconnected else { return }
        state.treadmillIsDisconnected = true
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = state.macIsAsleep ? nil : now
    }

    /// Stops the timeout clock while the Mac sleeps.
    public mutating func macWillSleep(at now: Date) {
        guard !state.macIsAsleep else { return }
        state.macIsAsleep = true
        if let since = state.disconnectedAwakeSince {
            state.disconnectedAwakeSeconds += max(0, now.timeIntervalSince(since))
            state.disconnectedAwakeSince = nil
        }
    }

    /// Restarts the timeout clock, if the treadmill is still disconnected.
    public mutating func macDidWake(at now: Date) {
        guard state.macIsAsleep else { return }
        state.macIsAsleep = false
        if state.treadmillIsDisconnected {
            state.disconnectedAwakeSince = now
        }
    }

    /// Call once on a tracker restored from saved state after the app relaunches.
    ///
    /// Both links are down at that point and the Mac is awake. Awake seconds counted
    /// toward the timeout before the save are kept, but nothing from before `now` is
    /// added, since the app wasn't running then.
    public mutating func restoredAfterRelaunch(at now: Date) {
        state.macIsAsleep = false
        if !state.treadmillIsDisconnected {
            state.treadmillIsDisconnected = true
            state.disconnectedAwakeSeconds = 0
        }
        state.disconnectedAwakeSince = now
        state.lastSpeedHundredthsKmh = nil
        strapDisconnected(at: now)
    }

    /// Ends the walk when a clock runs out: 15 seconds after a stop with the belt never seen still,
    /// or 2 awake minutes disconnected.
    ///
    /// Each tick also adds the disconnected awake time so far into the saved state, so a saved
    /// state knows how much of the timeout had passed.
    public mutating func tick(now: Date) -> [WalkEvent] {
        if let stopAt = state.stopRequestedAt, now.timeIntervalSince(stopAt) >= Self.stoppingTimeout {
            state.stopRequestedAt = nil
            return endWalkKeepingCounters(at: now)
        }
        guard state.treadmillIsDisconnected else { return [] }
        if let since = state.disconnectedAwakeSince, now > since {
            state.disconnectedAwakeSeconds += now.timeIntervalSince(since)
            state.disconnectedAwakeSince = now
        }
        guard state.walk != nil, state.disconnectedAwakeSeconds >= Self.disconnectTimeout else { return [] }
        state.lastSpeedHundredthsKmh = nil
        return endWalkKeepingCounters(at: now)
    }

    /// Ends the walk in progress, if there is one.
    ///
    /// Its counters are kept, with the treadmill and the time, so that if the treadmill's session
    /// carries on, a walk that starts soon counts only what's new.
    private mutating func endWalkKeepingCounters(at now: Date) -> [WalkEvent] {
        guard let walk = state.walk else { return [] }
        state.walk = nil
        state.pendingCounterDrop = nil
        state.carryOver = SessionCarryOver(counters: walk.current, lastHeardAt: walk.lastReadingAt, treadmillID: state.treadmillID)
        return [.ended(Self.totals(of: walk))]
    }

    /// Starts a walk from a reading if the reading shows any walking, returning its start time.
    ///
    /// If the last walk ended without the counters going lower (after a disconnect or a stop), on
    /// the same treadmill, the app last heard that session less than an hour ago, and this reading's
    /// distance and time are at or above where that walk left off, the treadmill session carried on,
    /// so only the difference counts toward the new walk. A reading like that which doesn't start a
    /// walk counts as hearing the session. Distance and time are the same rule that decides when counters
    /// have gone lower. Calories or steps that read a little lower than before count as no change,
    /// so the new walk never starts below zero.
    private mutating func startWalk(with reading: TreadmillReading, at now: Date) -> Date? {
        var baseline = Counters()
        if let previous = state.carryOver {
            let incoming = Self.counters(from: reading, carryingSteps: previous.counters.steps)
            if incoming.isBelow(previous.counters) || previous.treadmillID != state.treadmillID
                || now.timeIntervalSince(previous.lastHeardAt) > Self.carryOverWindow {
                state.carryOver = nil
            } else {
                baseline = previous.counters.lowest(with: incoming)
                if now.timeIntervalSince(previous.lastHeardAt) >= Self.carryOverRefreshInterval {
                    state.carryOver?.lastHeardAt = now
                }
            }
        }
        let current = Self.counters(from: reading, carryingSteps: baseline.steps)
        guard reading.speedHundredthsKmh > 0 || current.distanceMeters > baseline.distanceMeters else { return nil }
        state.carryOver = nil
        state.stopRequestedAt = nil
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
            treadmillSteps: state.walk.map(Self.treadmillCountsSteps) == true ? walkTotal.steps : nil,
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

    /// Whether the treadmill has sent a step count during the walk.
    ///
    /// A walk saved by an earlier version counts as yes. That version only connected to the
    /// WalkingPad MC11, which always sends a step count, even if it's 0 at first.
    private static func treadmillCountsSteps(_ walk: ActiveWalk) -> Bool {
        walk.treadmillSentSteps ?? true
    }

    /// Whether the strap has sent a cadence during the walk.
    ///
    /// A walk saved by an earlier version counts as yes if the strap counted any steps.
    private static func strapCountsSteps(_ walk: ActiveWalk) -> Bool {
        walk.strapSentCadence ?? (walk.strapSteps.steps > 0)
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
                treadmillTotal: treadmillCountsSteps(walk) ? sum.steps : nil,
                overlapTreadmill: walk.overlapTreadmillSteps,
                strapSteps: strapCountsSteps(walk) ? walk.strapSteps.steps : nil
            ),
            averageHeartRate: averageHeartRate,
            maxHeartRate: walk.maxHeartRate
        )
    }
}
