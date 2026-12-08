import Foundation

/// One saved walk, as shown in the History list and written to walks.csv.
public struct WalkRow: Equatable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var movingSeconds: Int
    public var distanceMeters: Int
    public var shownSteps: Int
    public var treadmillSteps: Int
    public var strapSteps: Int?
    public var stepsDisagreed: Bool
    public var averageHeartRate: Int?
    public var maxHeartRate: Int?
    public var kilocalories: Int
    /// Whether this is the walk happening now, whose numbers are still changing.
    public var isInProgress: Bool

    public init(id: UUID, startedAt: Date, movingSeconds: Int, distanceMeters: Int, shownSteps: Int,
                treadmillSteps: Int, strapSteps: Int?, stepsDisagreed: Bool, averageHeartRate: Int?,
                maxHeartRate: Int?, kilocalories: Int, isInProgress: Bool = false) {
        self.id = id
        self.startedAt = startedAt
        self.movingSeconds = movingSeconds
        self.distanceMeters = distanceMeters
        self.shownSteps = shownSteps
        self.treadmillSteps = treadmillSteps
        self.strapSteps = strapSteps
        self.stepsDisagreed = stepsDisagreed
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
        self.kilocalories = kilocalories
        self.isInProgress = isInProgress
    }
}

/// All the walks from one calendar day, with their combined distance.
public struct DaySection: Equatable, Sendable {
    public var day: Date
    public var totalDistanceMeters: Int
    public var walks: [WalkRow]

    public init(day: Date, totalDistanceMeters: Int, walks: [WalkRow]) {
        self.day = day
        self.totalDistanceMeters = totalDistanceMeters
        self.walks = walks
    }
}

public enum HistoryGrouping {
    /// Groups walks by the calendar day they started on. Days and the walks inside each day are newest first.
    public static func byDay(_ walks: [WalkRow], calendar: Calendar) -> [DaySection] {
        let grouped = Dictionary(grouping: walks) { calendar.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { day in
            let dayWalks = grouped[day]!.sorted { $0.startedAt > $1.startedAt }
            return DaySection(day: day, totalDistanceMeters: dayWalks.reduce(0) { $0 + $1.distanceMeters }, walks: dayWalks)
        }
    }
}
