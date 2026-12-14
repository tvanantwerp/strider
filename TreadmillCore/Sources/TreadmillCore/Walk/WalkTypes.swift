import Foundation

/// One moment of a walk, recorded each time the treadmill sends a reading.
public struct WalkSample: Codable, Equatable, Sendable {
    public var at: Date
    public var speedHundredthsKmh: Int
    /// Distance for the whole walk so far, not the treadmill's raw counter.
    public var distanceMeters: Int
    /// Treadmill steps for the whole walk so far, not the treadmill's raw counter.
    /// Nil when the treadmill hasn't sent a step count during this walk.
    public var treadmillSteps: Int?
    /// Nil unless the strap sent a heart rate in the last 5 seconds.
    public var heartRate: Int?
    /// Nil unless the strap sent a cadence in the last 5 seconds.
    public var cadence: Int?

    public init(at: Date, speedHundredthsKmh: Int, distanceMeters: Int, treadmillSteps: Int?, heartRate: Int?, cadence: Int?) {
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

    /// Each counter's lower value out of this and `other`.
    func lowest(with other: Counters) -> Counters {
        Counters(
            distanceMeters: min(distanceMeters, other.distanceMeters),
            elapsedSeconds: min(elapsedSeconds, other.elapsedSeconds),
            kilocalories: min(kilocalories, other.kilocalories),
            steps: min(steps, other.steps)
        )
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
    /// True once a treadmill reading in this walk has included a step count.
    ///
    /// Nil only in a walk in progress saved by an earlier version, before this was noted.
    var treadmillSentSteps: Bool? = false
    /// True once the strap has sent a cadence during this walk. Straps that send heart rate only never do.
    ///
    /// Nil only in a walk in progress saved by an earlier version, before this was noted.
    var strapSentCadence: Bool? = false
    var heartRateSum = 0
    var heartRateCount = 0
    var maxHeartRate: Int?
}

/// Where a walk left off, so that a walk that starts soon after in the same treadmill session counts only what's new.
public struct SessionCarryOver: Codable, Equatable, Sendable {
    /// The treadmill's counters at the walk's last reading.
    var counters: Counters
    /// When the app last heard this treadmill session: the walk's last reading, or a later reading
    /// between walks that showed the same session. Brought up to date at most every 5 minutes.
    var lastHeardAt: Date
    /// The treadmill the counters came from, if the app said which.
    var treadmillID: UUID?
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
    /// Only while this is true does the disconnect timeout count.
    var treadmillIsDisconnected = false
    /// Awake seconds counted toward the timeout before the current awake period began.
    var disconnectedAwakeSeconds: TimeInterval = 0
    /// When the current awake, disconnected period began. Nil while asleep or connected.
    var disconnectedAwakeSince: Date?
    var macIsAsleep = false
    /// Where the last walk left off, when it ended without the counters going lower: after 2 minutes
    /// disconnected, or after a stop. Kept until the next walk starts, or a reading shows it doesn't apply.
    var carryOver: SessionCarryOver?
    /// The treadmill that connected most recently, if the app said which.
    var treadmillID: UUID?
    /// When the treadmill said it was stopped or reset while the belt was moving. Cleared once
    /// the belt is seen still, 15 seconds pass, or a new walk starts. No new walk can start until then.
    var stopRequestedAt: Date?
    /// True after one reading with lower counters while the treadmill stayed connected. A second
    /// in a row ends the walk; a normal reading means the first was a bad packet.
    var pendingCounterDrop: Bool?
    /// True from when the treadmill reconnects until its first reading, so that reading is still
    /// treated as the first since the disconnect.
    var noReadingSinceDisconnect: Bool?

    public init() {}
}
