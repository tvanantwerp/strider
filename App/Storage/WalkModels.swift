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
    var treadmillSteps: Int
    var shownSteps: Int
    var strapSteps: Int?
    var stepsDisagreed: Bool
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
        treadmillSteps = totals.steps.treadmill
        shownSteps = totals.steps.shown
        strapSteps = totals.steps.strap
        stepsDisagreed = totals.steps.disagreed
        averageHeartRate = totals.averageHeartRate
        maxHeartRate = totals.maxHeartRate
    }

    /// The plain-value form used by history grouping and the screens.
    var row: WalkRow {
        WalkRow(
            id: id, startedAt: startedAt, movingSeconds: movingSeconds, distanceMeters: distanceMeters,
            shownSteps: shownSteps, treadmillSteps: treadmillSteps, strapSteps: strapSteps,
            stepsDisagreed: stepsDisagreed, averageHeartRate: averageHeartRate, maxHeartRate: maxHeartRate,
            kilocalories: kilocalories, isInProgress: isActive
        )
    }
}

/// The walk tracker's saved state while no walk is in progress. There is at most one.
///
/// It remembers the treadmill's counters from the end of the last walk, so that if the app quits
/// and the treadmill's session carries on, the next walk counts only what's new.
@Model
final class TrackerBetweenWalks {
    var trackerState: Data

    init(trackerState: Data) {
        self.trackerState = trackerState
    }
}

/// One saved moment of a walk. Mirrors `WalkSample`.
@Model
final class WalkSampleRecord {
    var at: Date
    var speedHundredthsKmh: Int
    var distanceMeters: Int
    var treadmillSteps: Int
    var heartRate: Int?
    var cadence: Int?
    var walk: Walk?

    init(_ sample: WalkSample) {
        at = sample.at
        speedHundredthsKmh = sample.speedHundredthsKmh
        distanceMeters = sample.distanceMeters
        treadmillSteps = sample.treadmillSteps
        heartRate = sample.heartRate
        cadence = sample.cadence
    }
}

extension WalkSampleRecord {
    /// The plain-value form used by the charts.
    var sample: WalkSample {
        WalkSample(at: at, speedHundredthsKmh: speedHundredthsKmh, distanceMeters: distanceMeters,
                   treadmillSteps: treadmillSteps, heartRate: heartRate, cadence: cadence)
    }
}
