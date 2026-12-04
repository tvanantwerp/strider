import Foundation

extension SpeedRange {
    /// The WalkingPad MC11: 1.0 to 12.0 km/h in steps of 0.1 km/h.
    public static let mc11 = SpeedRange(minimum: 100, maximum: 1200, increment: 10)
}

/// Works out the next speed for a speed-up or slow-down press.
public enum SpeedStepper {
    /// Returns the next speed in hundredths of a km/h.
    ///
    /// Metric moves one increment. Imperial moves 0.1 mph, then rounds to the nearest speed
    /// the treadmill accepts. Because 0.1 mph is not a whole number of increments, the
    /// rounding can land on the current speed, so it then moves one more increment.
    public static func next(
        from hundredthsKmh: Int,
        up: Bool,
        units: UnitSystem,
        range: SpeedRange = .mc11
    ) -> Int {
        let step = range.increment
        let direction = up ? 1 : -1
        let current = roundToGrid(Double(hundredthsKmh), step: step)

        var target = current + direction * step
        if units == .imperial {
            let mph = (Double(hundredthsKmh) / 100 * 1000 / UnitSystem.metersPerMile * 10).rounded() / 10
            let newMph = mph + Double(direction) / 10
            let kmh100 = newMph * UnitSystem.metersPerMile / 1000 * 100
            target = roundToGrid(kmh100, step: step)
            if target == current {
                target += direction * step
            }
        }
        return min(max(target, range.minimum), range.maximum)
    }

    private static func roundToGrid(_ value: Double, step: Int) -> Int {
        Int((value / Double(step)).rounded()) * step
    }
}
