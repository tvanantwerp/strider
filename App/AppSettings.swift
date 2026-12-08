import Foundation
import Observation
import TreadmillCore

/// The owner's settings and the remembered devices, saved in `UserDefaults` as soon as they change.
@Observable @MainActor final class AppSettings {
    private enum Key {
        static let units = "units"
        static let launchAtLogin = "launchAtLogin"
        static let loginItemSetUp = "loginItemSetUp"
        static let treadmillID = "treadmillID"
        static let strapID = "strapID"
        static let age = "age"
        static let maxHeartRate = "maxHeartRate"
        static let restingHeartRate = "restingHeartRate"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Miles and mph, or kilometres and km/h. Imperial unless the owner changes it.
    var units: UnitSystem {
        didSet { defaults.set(units.rawValue, forKey: Key.units) }
    }

    /// Whether the app opens when the owner logs in. On unless the owner turns it off.
    var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    /// Whether the app has already added its login item on its first real launch.
    /// After that, the login item's real state decides `launchAtLogin`.
    var loginItemSetUp: Bool {
        didSet { defaults.set(loginItemSetUp, forKey: Key.loginItemSetUp) }
    }

    /// The Bluetooth identifier of the treadmill found last time, so the app reconnects to that one.
    var treadmillID: UUID? {
        didSet { defaults.set(treadmillID?.uuidString, forKey: Key.treadmillID) }
    }

    /// The Bluetooth identifier of the heart-rate strap found last time.
    var strapID: UUID? {
        didSet { defaults.set(strapID?.uuidString, forKey: Key.strapID) }
    }

    /// The owner's age in years, used to estimate their max heart rate. Not set unless the owner enters it.
    var age: Int? {
        didSet { defaults.set(age, forKey: Key.age) }
    }

    /// The owner's own max heart rate in bpm, used instead of the estimate from their age.
    var maxHeartRate: Int? {
        didSet { defaults.set(maxHeartRate, forKey: Key.maxHeartRate) }
    }

    /// The owner's resting heart rate in bpm. When set, zones are measured from it up to the max.
    var restingHeartRate: Int? {
        didSet { defaults.set(restingHeartRate, forKey: Key.restingHeartRate) }
    }

    /// The heart-rate zones shaded behind the heart-rate chart, worked out from the three numbers above.
    var heartRateZones: HeartRateZones {
        HeartRateZones(age: age, maxHeartRate: maxHeartRate, restingHeartRate: restingHeartRate)
    }

    /// Loads the saved settings. Tests pass their own throwaway `UserDefaults` suite.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        units = defaults.string(forKey: Key.units).flatMap(UnitSystem.init(rawValue:)) ?? .imperial
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? true
        loginItemSetUp = defaults.bool(forKey: Key.loginItemSetUp)
        treadmillID = defaults.string(forKey: Key.treadmillID).flatMap(UUID.init(uuidString:))
        strapID = defaults.string(forKey: Key.strapID).flatMap(UUID.init(uuidString:))
        age = defaults.object(forKey: Key.age) as? Int
        maxHeartRate = defaults.object(forKey: Key.maxHeartRate) as? Int
        restingHeartRate = defaults.object(forKey: Key.restingHeartRate) as? Int
    }
}
