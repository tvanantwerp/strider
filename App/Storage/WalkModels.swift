import Foundation
import SwiftData
import TreadmillCore

/// One saved walk. The active walk is updated as readings arrive; an ended walk is final.
@Model
final class Walk {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var isActive: Bool
    var distanceMeters: Int
    var movingSeconds: Int
    var kilocalories: Int
    /// The treadmill's step count, or 0 when it didn't count steps. See `treadmillCountedSteps`.
    var treadmillSteps: Int
    /// The step count to show, or 0 when nothing counted steps.
    var shownSteps: Int
    var strapSteps: Int?
    var stepsDisagreed: Bool
    /// Whether the treadmill sent a step count during the walk. Nil for walks saved before the app noted it.
    /// Use `treadmillCounted`, which knows what nil means.
    var treadmillCountedSteps: Bool?
    var averageHeartRate: Int?
    var maxHeartRate: Int?
    /// The walk tracker's saved state, kept only while the walk is active so it can resume after a relaunch.
    var trackerState: Data?
    @Relationship(deleteRule: .cascade, inverse: \WalkSampleRecord.walk) var samples: [WalkSampleRecord] = []

    init(startedAt: Date) {
        id = UUID()
        self.startedAt = startedAt
        isActive = true
        distanceMeters = 0
        movingSeconds = 0
        kilocalories = 0
        treadmillSteps = 0
        shownSteps = 0
        stepsDisagreed = false
    }

    /// Copies a tracker's running totals onto this walk.
    func apply(_ totals: WalkTotals) {
        startedAt = totals.startedAt
        distanceMeters = totals.distanceMeters
        movingSeconds = totals.movingSeconds
        kilocalories = totals.kilocalories
        treadmillSteps = totals.steps.treadmill ?? 0
        treadmillCountedSteps = totals.steps.treadmill != nil
        shownSteps = totals.steps.shown ?? 0
        strapSteps = totals.steps.strap
        stepsDisagreed = totals.steps.disagreed
        averageHeartRate = totals.averageHeartRate
        maxHeartRate = totals.maxHeartRate
    }

    /// Whether the treadmill sent a step count during the walk.
    ///
    /// Walks saved before this was noted count as yes. The only earlier version connected just to the
    /// WalkingPad MC11, which always sends a step count, even if it's 0 at first.
    var treadmillCounted: Bool { treadmillCountedSteps ?? true }

    /// The walk's step counts, with nil for any count it doesn't have.
    var steps: StepSummary {
        StepSummary(savedShown: shownSteps, treadmill: treadmillSteps, treadmillCounted: treadmillCounted,
                    strap: strapSteps, disagreed: stepsDisagreed)
    }

    /// The plain-value form used by history grouping and the screens.
    var row: WalkRow {
        WalkRow(
            id: id, startedAt: startedAt, movingSeconds: movingSeconds, distanceMeters: distanceMeters,
            steps: steps, averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate,
            kilocalories: kilocalories, isInProgress: isActive
        )
    }
}

/// One saved moment of a walk. Mirrors `WalkSample`.
@Model
final class WalkSampleRecord {
    var at: Date
    var speedHundredthsKmh: Int
    var distanceMeters: Int
    /// The treadmill's steps so far, or 0 when it doesn't count steps. Whether it does is kept on the walk.
    var treadmillSteps: Int
    var heartRate: Int?
    var cadence: Int?
    var walk: Walk?

    init(_ sample: WalkSample) {
        at = sample.at
        speedHundredthsKmh = sample.speedHundredthsKmh
        distanceMeters = sample.distanceMeters
        treadmillSteps = sample.treadmillSteps ?? 0
        heartRate = sample.heartRate
        cadence = sample.cadence
    }
}

extension WalkSampleRecord {
    /// The plain-value form used by the charts and the export.
    ///
    /// The steps are nil when the walk's treadmill didn't count steps.
    var sample: WalkSample {
        let treadmillCounted = walk?.treadmillCounted ?? true
        return WalkSample(at: at, speedHundredthsKmh: speedHundredthsKmh, distanceMeters: distanceMeters,
                          treadmillSteps: treadmillCounted ? treadmillSteps : nil, heartRate: heartRate, cadence: cadence)
    }
}
