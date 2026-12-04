import Foundation

/// Decides where walks start and end, and keeps each walk's totals.
///
/// One walk can span several stretches of belt movement. The treadmill sends
/// nothing while paused, so silence never ends a walk. A walk ends only when the
/// treadmill has been disconnected for 120 seconds of awake Mac time, or when it
/// reconnects with counters lower than before.
public struct WalkTracker: Sendable {
    /// Everything the tracker knows. Save it to resume a walk after relaunch.
    public var state: WalkTrackerState

    /// How long a heart rate or cadence reading counts as current.
    static let freshFor: TimeInterval = 5
    /// Longest gap between two treadmill readings whose step increase may count toward the overlap.
    static let maxOverlapGap: TimeInterval = 5
    /// Awake seconds of treadmill disconnection that end a walk.
    static let disconnectTimeout: TimeInterval = 120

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
    public mutating func ingest(_ reading: TreadmillReading, at now: Date) -> [WalkEvent] {
        var events: [WalkEvent] = []
        let reconnected = state.treadmillIsDisconnected
        let beltWasMoving = isBeltMoving
        state.treadmillIsDisconnected = false
        state.disconnectedAwakeSeconds = 0
        state.disconnectedAwakeSince = nil
        state.lastSpeedHundredthsKmh = reading.speedHundredthsKmh

        if var walk = state.walk {
            let incoming = Self.counters(from: reading, carryingSteps: walk.current.steps)
            if incoming.isBelow(walk.current) {
                if reconnected {
                    events.append(.ended(Self.totals(of: walk)))
                    state.walk = nil
                } else {
                    walk.completed = walk.completed + walk.current
                    walk.current = Self.counters(from: reading, carryingSteps: 0)
                    walk.lastReadingAt = now
                    state.walk = walk
                }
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

        if state.walk == nil {
            guard reading.speedHundredthsKmh > 0 || reading.distanceMeters > 0 else { return events }
            let startedAt = now - TimeInterval(reading.elapsedSeconds)
            state.walk = ActiveWalk(
                startedAt: startedAt,
                current: Self.counters(from: reading, carryingSteps: 0),
                lastReadingAt: now
            )
            events.append(.started(at: startedAt))
        }

        events.append(.sample(recordSample(reading, at: now)))
        return events
    }

    /// Records the latest heart rate from the strap.
    public mutating func ingestHeartRate(_ bpm: Int, at now: Date) {
        state.lastHeartRate = TimedValue(value: bpm, at: now)
    }

    /// Records the latest cadence from the strap and, during a walk, adds it to the strap's step count.
    public mutating func ingestCadence(_ perMinute: Int, at now: Date) {
        state.lastCadence = TimedValue(value: perMinute, at: now)
        // While the treadmill is disconnected its steps can't count toward the overlap,
        // so the strap's steps mustn't either, or the two counts would drift apart.
        let countable = isBeltMoving && !state.treadmillIsDisconnected
        state.walk?.strapSteps.add(cadencePerMinute: perMinute, at: now, beltMoving: countable)
    }

    /// Forgets the strap's last values so nothing from before the disconnect is counted.
    public mutating func strapDisconnected(at now: Date) {
        state.lastHeartRate = nil
        state.lastCadence = nil
        state.walk?.strapSteps.strapDisconnected()
    }

    /// Starts counting toward the timeout. Calling it again while already disconnected changes nothing.
    public mutating func treadmillDisconnected(at now: Date) {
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

    /// Ends the walk once the treadmill has been disconnected for 120 seconds of awake time.
    public mutating func tick(now: Date) -> [WalkEvent] {
        guard let walk = state.walk, state.treadmillIsDisconnected else { return [] }
        var awake = state.disconnectedAwakeSeconds
        if let since = state.disconnectedAwakeSince {
            awake += max(0, now.timeIntervalSince(since))
        }
        guard awake >= Self.disconnectTimeout else { return [] }
        state.walk = nil
        return [.ended(Self.totals(of: walk))]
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
