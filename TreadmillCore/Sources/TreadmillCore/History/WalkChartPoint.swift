import Foundation

/// One point on a walk's speed and heart-rate chart.
public struct WalkChartPoint: Equatable, Sendable {
    public var at: Date
    /// The speed in the chosen units (mph or km/h).
    public var speed: Double
    public var heartRate: Int?

    public init(at: Date, speed: Double, heartRate: Int?) {
        self.at = at
        self.speed = speed
        self.heartRate = heartRate
    }

    /// The chart points for a walk's samples, oldest first.
    ///
    /// A long walk has a sample a second, far more than a chart can show, so this keeps every nth
    /// sample to stay at or under `maxPoints`. The first and last samples are always kept.
    public static func points(from samples: [WalkSample], units: UnitSystem, maxPoints: Int = 600) -> [WalkChartPoint] {
        guard !samples.isEmpty else { return [] }
        let sorted = samples.sorted { $0.at < $1.at }
        let stride = max(1, Int((Double(sorted.count) / Double(max(maxPoints - 1, 1))).rounded(.up)))
        var kept = Swift.stride(from: 0, to: sorted.count, by: stride).map { sorted[$0] }
        if kept.last != sorted.last, let last = sorted.last {
            if kept.count >= maxPoints { kept.removeLast() }
            kept.append(last)
        }
        return kept.map {
            WalkChartPoint(at: $0.at, speed: units.speedValue(hundredthsKmh: Double($0.speedHundredthsKmh)), heartRate: $0.heartRate)
        }
    }
}
