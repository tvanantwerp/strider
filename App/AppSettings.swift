import Foundation
import Observation
import TreadmillCore

/// A device the owner has chosen, remembered by its Bluetooth identifier.
struct SavedDevice: Equatable, Sendable {
    var id: UUID
    /// The name the device gave when it connected. Nil for a device saved before names were kept, until it connects again.
    var name: String?
}

/// The owner's settings and the remembered devices, saved in `UserDefaults` as soon as they change.
///
/// With `savesChanges` off, the settings start from what is saved but never write a change back.
@Observable @MainActor final class AppSettings {
    private enum Key {
        static let units = "units"
        static let launchAtLogin = "launchAtLogin"
        static let loginItemSetUp = "loginItemSetUp"
        static let treadmillID = "treadmillID"
        static let treadmillName = "treadmillName"
        static let strapID = "strapID"
        static let strapName = "strapName"
        static let age = "age"
        static let maxHeartRate = "maxHeartRate"
        static let restingHeartRate = "restingHeartRate"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let savesChanges: Bool

    /// Runs `write` against the defaults, unless this instance was made not to save.
    private func save(_ write: (UserDefaults) -> Void) {
        if savesChanges { write(defaults) }
    }

    private func save(_ device: SavedDevice?, idKey: String, nameKey: String) {
        save { defaults in
            defaults.set(device?.id.uuidString, forKey: idKey)
            defaults.set(device?.name, forKey: nameKey)
        }
    }

    private static func savedDevice(in defaults: UserDefaults, idKey: String, nameKey: String) -> SavedDevice? {
        guard let id = defaults.string(forKey: idKey).flatMap(UUID.init(uuidString:)) else { return nil }
        return SavedDevice(id: id, name: defaults.string(forKey: nameKey))
    }

    /// Miles and mph, or kilometres and km/h. Imperial unless the owner changes it.
    var units: UnitSystem {
        didSet { save { $0.set(units.rawValue, forKey: Key.units) } }
    }

    /// Whether the app opens when the owner logs in. On unless the owner turns it off.
    var launchAtLogin: Bool {
        didSet { save { $0.set(launchAtLogin, forKey: Key.launchAtLogin) } }
    }

    /// Whether the app has already added its login item on its first real launch.
    /// After that, the login item's real state decides `launchAtLogin`.
    var loginItemSetUp: Bool {
        didSet { save { $0.set(loginItemSetUp, forKey: Key.loginItemSetUp) } }
    }

    /// The treadmill the owner chose, so the app reconnects to that one.
    var treadmill: SavedDevice? {
        didSet { save(treadmill, idKey: Key.treadmillID, nameKey: Key.treadmillName) }
    }

    /// The heart rate monitor the owner chose.
    var heartRateMonitor: SavedDevice? {
        didSet { save(heartRateMonitor, idKey: Key.strapID, nameKey: Key.strapName) }
    }

    /// The saved treadmill or heart rate monitor, picked by kind.
    subscript(device kind: DeviceKind) -> SavedDevice? {
        get {
            switch kind {
            case .treadmill: treadmill
            case .heartRateMonitor: heartRateMonitor
            }
        }
        set {
            switch kind {
            case .treadmill: treadmill = newValue
            case .heartRateMonitor: heartRateMonitor = newValue
            }
        }
    }

    /// The owner's age in years, used to estimate their max heart rate. Not set unless the owner enters it.
    var age: Int? {
        didSet { save { $0.set(age, forKey: Key.age) } }
    }

    /// The owner's own max heart rate in bpm, used instead of the estimate from their age.
    var maxHeartRate: Int? {
        didSet { save { $0.set(maxHeartRate, forKey: Key.maxHeartRate) } }
    }

    /// The owner's resting heart rate in bpm. When set, zones are measured from it up to the max.
    var restingHeartRate: Int? {
        didSet { save { $0.set(restingHeartRate, forKey: Key.restingHeartRate) } }
    }

    /// The heart-rate zones shaded behind the heart-rate chart, worked out from the three numbers above.
    var heartRateZones: HeartRateZones {
        HeartRateZones(age: age, maxHeartRate: maxHeartRate, restingHeartRate: restingHeartRate)
    }

    /// Loads the saved settings. Tests pass their own throwaway `UserDefaults` suite.
    init(defaults: UserDefaults = .standard, savesChanges: Bool = true) {
        self.defaults = defaults
        self.savesChanges = savesChanges
        units = defaults.string(forKey: Key.units).flatMap(UnitSystem.init(rawValue:)) ?? .imperial
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? true
        loginItemSetUp = defaults.bool(forKey: Key.loginItemSetUp)
        treadmill = Self.savedDevice(in: defaults, idKey: Key.treadmillID, nameKey: Key.treadmillName)
        heartRateMonitor = Self.savedDevice(in: defaults, idKey: Key.strapID, nameKey: Key.strapName)
        age = defaults.object(forKey: Key.age) as? Int
        maxHeartRate = defaults.object(forKey: Key.maxHeartRate) as? Int
        restingHeartRate = defaults.object(forKey: Key.restingHeartRate) as? Int
    }
}
