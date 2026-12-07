import Foundation

/// Whether the user sees miles and mph, or kilometres and km/h.
public enum UnitSystem: String, Codable, CaseIterable, Sendable {
    case imperial, metric

    static let metersPerMile = 1609.344

    public var speedLabel: String {
        switch self {
        case .imperial: "mph"
        case .metric: "km/h"
        }
    }

    public var distanceLabel: String {
        switch self {
        case .imperial: "mi"
        case .metric: "km"
        }
    }

    /// Formats a speed given in hundredths of a km/h, with one decimal and a "." separator.
    public func formatSpeed(hundredthsKmh: Int) -> String {
        String(format: "%.1f", speedValue(hundredthsKmh: Double(hundredthsKmh)))
    }

    /// Formats a distance given in meters, with two decimals and a "." separator. Also used as the Copy text.
    public func formatDistance(meters: Int) -> String {
        let value = switch self {
        case .imperial: Double(meters) / Self.metersPerMile
        case .metric: Double(meters) / 1000
        }
        return String(format: "%.2f", value)
    }

    /// A speed given in hundredths of a km/h, as a number in this unit system.
    public func speedValue(hundredthsKmh: Double) -> Double {
        let kmh = hundredthsKmh / 100
        switch self {
        case .imperial: return kmh * 1000 / Self.metersPerMile
        case .metric: return kmh
        }
    }
}
