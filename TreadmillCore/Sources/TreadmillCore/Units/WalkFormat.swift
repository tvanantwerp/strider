import Foundation

/// Text for the live walk numbers. It looks the same whatever the Mac's language settings,
/// like the speed and distance text from `UnitSystem`.
public enum WalkFormat {
    private static let grouping = Locale(identifier: "en_US")

    /// Seconds as hours, minutes and seconds, such as `1:58:09`.
    public static func clock(seconds: Int) -> String {
        let seconds = max(seconds, 0)
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    /// A step count with commas between thousands, such as `11,760`.
    public static func steps(_ count: Int) -> String {
        count.formatted(.number.locale(grouping))
    }

    /// The menu bar text during a walk, such as `2.5 mph · 4.89 mi`.
    public static func menuBar(speedHundredthsKmh: Int, distanceMeters: Int, units: UnitSystem) -> String {
        let speed = units.formatSpeed(hundredthsKmh: speedHundredthsKmh)
        let distance = units.formatDistance(meters: distanceMeters)
        return "\(speed) \(units.speedLabel) · \(distance) \(units.distanceLabel)"
    }
}
