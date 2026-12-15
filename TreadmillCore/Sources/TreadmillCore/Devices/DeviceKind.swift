import Foundation

/// The kinds of Bluetooth device Strider can use.
///
/// A treadmill is spotted by the Fitness Machine service (1826). The
/// KS-AP-MC11 is also matched by its exact name, because it may not announce
/// that service while it is being searched for. A heart rate monitor is
/// spotted by the Heart Rate service (180D); its name doesn't matter.
public enum DeviceKind: String, CaseIterable, Identifiable, Sendable {
    case treadmill, heartRateMonitor

    public var id: String { rawValue }

    /// The other kind: the heart rate monitor for the treadmill, and the other way round.
    public var other: DeviceKind {
        switch self {
        case .treadmill: .heartRateMonitor
        case .heartRateMonitor: .treadmill
        }
    }

    /// Whether a nearby device with this name and these announced services is
    /// this kind of device. Service IDs may be short ("1826"), long
    /// ("00001826-0000-1000-8000-00805F9B34FB"), in any letter case.
    public func matches(name: String?, advertisedServices: [String]) -> Bool {
        let services = Set(advertisedServices.map(Self.shortForm))
        switch self {
        case .treadmill:
            return services.contains("1826") || name == "KS-AP-MC11"
        case .heartRateMonitor:
            return services.contains("180D")
        }
    }

    private static let longSuffix = "-0000-1000-8000-00805F9B34FB"

    /// The 4-letter form of a standard Bluetooth ID, such as "1826", in capitals. Other IDs are just put in capitals.
    static func shortForm(_ service: String) -> String {
        let upper = service.uppercased()
        if upper.count == 36, upper.hasPrefix("0000"), upper.hasSuffix(longSuffix) {
            return String(upper.dropFirst(4).prefix(4))
        }
        return upper
    }
}
