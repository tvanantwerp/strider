import Foundation

/// One moment of a walk, recorded each time the treadmill sends a reading.
public struct WalkSample: Codable, Equatable, Sendable {
    public var at: Date
    public var speedHundredthsKmh: Int
    /// Distance for the whole walk so far, not the treadmill's raw counter.
    public var distanceMeters: Int
    /// Treadmill steps for the whole walk so far, not the treadmill's raw counter.
    public var treadmillSteps: Int
    /// Nil unless the strap sent a heart rate in the last 5 seconds.
    public var heartRate: Int?
    /// Nil unless the strap sent a cadence in the last 5 seconds.
    public var cadence: Int?

    public init(at: Date, speedHundredthsKmh: Int, distanceMeters: Int, treadmillSteps: Int, heartRate: Int?, cadence: Int?) {
        self.at = at
        self.speedHundredthsKmh = speedHundredthsKmh
        self.distanceMeters = distanceMeters
        self.treadmillSteps = treadmillSteps
        self.heartRate = heartRate
        self.cadence = cadence
    }
}

/// The running totals for one walk.
public struct WalkTotals: Equatable, Sendable {
    public var startedAt: Date
    public var distanceMeters: Int
    /// Time the belt was moving, from the treadmill's elapsed-time counter.
    public var movingSeconds: Int
    public var kilocalories: Int
    public var steps: StepSummary
    /// Average heart rate over samples taken while the belt was moving.
    public var averageHeartRate: Int?
    /// Highest heart rate over samples taken while the belt was moving.
    public var maxHeartRate: Int?

    public init(
        startedAt: Date,
        distanceMeters: Int,
        movingSeconds: Int,
        kilocalories: Int,
        steps: StepSummary,
        averageHeartRate: Int?,
        maxHeartRate: Int?
    ) {
        self.startedAt = startedAt
        self.distanceMeters = distanceMeters
        self.movingSeconds = movingSeconds
        self.kilocalories = kilocalories
        self.steps = steps
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
    }
}

/// What the walk tracker reports back after a reading or a clock tick.
public enum WalkEvent: Equatable, Sendable {
    case started(at: Date)
    case sample(WalkSample)
    case ended(WalkTotals)
}

/// The treadmill's counters, added together over one or more stretches.
struct Counters: Codable, Equatable, Sendable {
    var distanceMeters = 0
    var elapsedSeconds = 0
    var kilocalories = 0
    var steps = 0

    static func + (lhs: Counters, rhs: Counters) -> Counters {
        Counters(
            distanceMeters: lhs.distanceMeters + rhs.distanceMeters,
            elapsedSeconds: lhs.elapsedSeconds + rhs.elapsedSeconds,
            kilocalories: lhs.kilocalories + rhs.kilocalories,
            steps: lhs.steps + rhs.steps
        )
    }

    static func - (lhs: Counters, rhs: Counters) -> Counters {
        Counters(
            distanceMeters: lhs.distanceMeters - rhs.distanceMeters,
            elapsedSeconds: lhs.elapsedSeconds - rhs.elapsedSeconds,
            kilocalories: lhs.kilocalories - rhs.kilocalories,
            steps: lhs.steps - rhs.steps
        )
    }

    /// True when every counter is at or above the one in `other`.
    func isAtOrAbove(_ other: Counters) -> Bool {
        distanceMeters >= other.distanceMeters && elapsedSeconds >= other.elapsedSeconds
            && kilocalories >= other.kilocalories && steps >= other.steps
    }

    /// True when distance or elapsed time is lower than in `other`, meaning the treadmill reset its counters.
    func isBelow(_ other: Counters) -> Bool {
        elapsedSeconds < other.elapsedSeconds || distanceMeters < other.distanceMeters
    }
}

/// Everything about the walk in progress.
struct ActiveWalk: Codable, Equatable, Sendable {
    var startedAt: Date
    /// Added to `current` to give the walk's totals.
    ///
    /// Negative when the walk began in a treadmill session that an earlier walk
    /// already counted, so that the earlier part isn't counted twice. Otherwise zero.
    var completed = Counters()
    /// The treadmill's counters at the latest reading of the current stretch.
    var current: Counters
    var lastReadingAt: Date
    /// Treadmill steps counted while the strap was also counting.
    var overlapTreadmillSteps = 0
    var strapSteps = StrapStepAccumulator()
    var heartRateSum = 0
    var heartRateCount = 0
    var maxHeartRate: Int?
}

/// Counts seconds while the Mac is awake, and stands still while it sleeps.
struct AwakeClock: Codable, Equatable, Sendable {
    /// Awake seconds counted before the current awake period began.
    var countedSeconds: TimeInterval = 0
    /// When the current awake period began. Nil while the Mac sleeps.
    var awakeSince: Date?

    /// A clock at zero that counts from `now`, or from when the Mac next wakes if it is asleep.
    init(startingAt now: Date, macIsAsleep: Bool) {
        awakeSince = macIsAsleep ? nil : now
    }

    /// All awake seconds counted up to `now`.
    func seconds(at now: Date) -> TimeInterval {
        countedSeconds + max(0, now.timeIntervalSince(awakeSince ?? now))
    }

    /// Stops counting while the Mac sleeps.
    mutating func pause(at now: Date) {
        countedSeconds = seconds(at: now)
        awakeSince = nil
    }

    /// Counts again from `now`, once the Mac wakes.
    mutating func resume(at now: Date) {
        if awakeSince == nil { awakeSince = now }
    }
}

/// A value from the strap and when it arrived.
struct TimedValue: Codable, Equatable, Sendable {
    var value: Int
    var at: Date
}

/// Everything the walk tracker knows, saved so a walk can resume after the app relaunches.
public struct WalkTrackerState: Codable, Equatable, Sendable {
    var walk: ActiveWalk?
    /// Speed in the most recent treadmill reading, or nil if there has been none.
    var lastSpeedHundredthsKmh: Int?
    var lastHeartRate: TimedValue?
    var lastCadence: TimedValue?
    /// True from `treadmillDisconnected` until the treadmill connects again or sends a reading.
    var treadmillIsDisconnected = false
    /// Awake seconds counted toward the timeout before the current awake period began.
    var disconnectedAwakeSeconds: TimeInterval = 0
    /// When the current awake, disconnected period began. Nil while asleep or connected.
    var disconnectedAwakeSince: Date?
    var macIsAsleep = false
    /// The treadmill's counters when the last walk ended without them going lower: after 2 minutes
    /// disconnected, after a stop, or after a long time with the belt still. Kept until the next
    /// walk starts or a reading shows lower counters.
    var timedOutCounters: Counters?
    /// Counts awake seconds the belt has been still while the treadmill is connected, including
    /// silence since it connected. Nil while the belt is moving or the treadmill is disconnected.
    var beltStillClock: AwakeClock?
    /// When the treadmill said it was stopped or reset while the belt was moving. Cleared once
    /// the belt is seen still or 15 seconds pass. No new walk can start until then.
    var stopRequestedAt: Date?

    public init() {}
}
