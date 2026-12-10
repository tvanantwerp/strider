import Foundation

/// How strong a nearby device's signal is, roughly.
public enum SignalStrength: Int, Comparable, Sendable {
    case unknown, weak, fair, strong

    /// Turns a raw signal reading into a band. A reading of 0 or more means
    /// there is no real reading (CoreBluetooth sends 127 for that).
    public init(rssi: Int) {
        if rssi >= 0 {
            self = .unknown
        } else if rssi >= -60 {
            self = .strong
        } else if rssi >= -75 {
            self = .fair
        } else {
            self = .weak
        }
    }

    public static func < (lhs: SignalStrength, rhs: SignalStrength) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// A compatible device seen nearby.
public struct FoundDevice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String?
    public var signal: SignalStrength

    public init(id: UUID, name: String?, signal: SignalStrength) {
        self.id = id
        self.name = name
        self.signal = signal
    }
}

/// The devices seen so far, each listed once, strongest signal first.
///
/// Signal is grouped into bands, so small wobbles in a reading don't shuffle
/// the rows. Within a band, named devices come first, sorted by name.
public struct FoundDeviceList: Equatable, Sendable {
    public private(set) var devices: [FoundDevice] = []

    public init() {}

    /// Records a sighting. A missing signal reading or a missing name never
    /// replaces what is already known.
    public mutating func saw(id: UUID, name: String?, rssi: Int) {
        let signal = SignalStrength(rssi: rssi)
        let name = (name?.isEmpty ?? true) ? nil : name
        if let index = devices.firstIndex(where: { $0.id == id }) {
            if signal != .unknown { devices[index].signal = signal }
            if let name { devices[index].name = name }
        } else {
            devices.append(FoundDevice(id: id, name: name, signal: signal))
        }
        devices.sort(by: Self.isListedBefore)
    }

    private static func isListedBefore(_ a: FoundDevice, _ b: FoundDevice) -> Bool {
        if a.signal != b.signal { return a.signal > b.signal }
        switch (a.name, b.name) {
        case let (x?, y?):
            let order = x.localizedStandardCompare(y)
            if order != .orderedSame { return order == .orderedAscending }
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): break
        }
        return a.id.uuidString < b.id.uuidString
    }
}
