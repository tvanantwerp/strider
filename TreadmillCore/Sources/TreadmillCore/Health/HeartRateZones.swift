import Foundation

/// The five heart-rate zones, worked out from what the owner has entered in Settings.
///
/// The top of the scale is the owner's maximum heart rate. If they've entered one it is used as is;
/// otherwise it is estimated from their age with the Tanaka formula, 208 − 0.7 × age, which fits
/// adults of all ages better than the older 220 − age. With no age either, a 40-year-old is assumed.
///
/// Zones 1 to 5 start at 50%, 60%, 70%, 80% and 90% of the maximum. If the owner has also entered a
/// resting heart rate, the percentages are taken of the gap between resting and maximum and added
/// to the resting rate (the Karvonen, or heart-rate-reserve, method), which suits fitter people better.
///
/// Numbers outside believable ranges are ignored, as though they hadn't been entered.
public struct HeartRateZones: Equatable, Sendable {
    /// Where the maximum heart rate came from.
    public enum Source: Equatable, Sendable {
        /// The owner entered their maximum heart rate.
        case enteredMax
        /// Estimated from the age the owner entered.
        case age(Int)
        /// Estimated from an assumed age, because nothing usable was entered.
        case assumedAge(Int)
    }

    /// One zone's shaded stripe on a chart, already trimmed to the chart's range.
    public struct Band: Equatable, Sendable {
        public var zone: Int
        public var lower: Double
        public var upper: Double

        public init(zone: Int, lower: Double, upper: Double) {
            self.zone = zone
            self.lower = lower
            self.upper = upper
        }
    }

    /// The age assumed when the owner hasn't entered one.
    public static let assumedAge = 40
    public static let ageRange = 10...100
    public static let maxHeartRateRange = 100...230
    public static let restingHeartRateRange = 30...110

    public let maxHeartRate: Int
    /// The resting heart rate in use, or nil when zones are plain percentages of the maximum.
    public let restingHeartRate: Int?
    public let source: Source
    /// Six heart rates: where zones 1 to 5 start, then the maximum.
    public let boundaries: [Int]

    public init(age: Int?, maxHeartRate: Int?, restingHeartRate: Int?) {
        if let entered = maxHeartRate, Self.maxHeartRateRange.contains(entered) {
            self.maxHeartRate = entered
            source = .enteredMax
        } else if let age, Self.ageRange.contains(age) {
            self.maxHeartRate = Self.estimatedMaxHeartRate(age: age)
            source = .age(age)
        } else {
            self.maxHeartRate = Self.estimatedMaxHeartRate(age: Self.assumedAge)
            source = .assumedAge(Self.assumedAge)
        }

        // A resting rate within 20 bpm of the maximum would squash the zones together, so it's dropped.
        if let resting = restingHeartRate, Self.restingHeartRateRange.contains(resting), resting < self.maxHeartRate - 20 {
            self.restingHeartRate = resting
        } else {
            self.restingHeartRate = nil
        }

        let floor = Double(self.restingHeartRate ?? 0)
        let reserve = Double(self.maxHeartRate) - floor
        boundaries = [0.5, 0.6, 0.7, 0.8, 0.9, 1.0].map { Int((floor + $0 * reserve).rounded()) }
    }

    /// The Tanaka estimate of maximum heart rate, 208 − 0.7 × age, to the nearest beat.
    public static func estimatedMaxHeartRate(age: Int) -> Int {
        Int((208 - 0.7 * Double(age)).rounded())
    }

    /// The zone, 1 to 5, a heart rate falls in, or nil if it's below zone 1.
    /// Anything above the maximum counts as zone 5.
    public func zone(for bpm: Int) -> Int? {
        guard bpm >= boundaries[0] else { return nil }
        return (1...4).last { bpm >= boundaries[$0] }.map { $0 + 1 } ?? 1
    }

    /// The zone stripes that show within a chart's heart-rate range. Zone 5 runs to the top of the chart.
    public func bands(in range: ClosedRange<Double>) -> [Band] {
        (1...5).compactMap { zone in
            let lower = max(Double(boundaries[zone - 1]), range.lowerBound)
            let upper = zone == 5 ? range.upperBound : min(Double(boundaries[zone]), range.upperBound)
            return lower < upper ? Band(zone: zone, lower: lower, upper: upper) : nil
        }
    }

    /// A heart-rate range for a chart of these readings: at least 5 bpm of room above and below,
    /// rounded out to tens. Nil when there are no readings.
    ///
    /// The chart sets this itself, rather than letting the zone stripes stretch it to fit them all.
    public static func chartRange(for heartRates: [Int]) -> ClosedRange<Double>? {
        guard let low = heartRates.min(), let high = heartRates.max() else { return nil }
        let bottom = (Double(low - 5) / 10).rounded(.down) * 10
        let top = (Double(high + 5) / 10).rounded(.up) * 10
        return bottom...top
    }
}
