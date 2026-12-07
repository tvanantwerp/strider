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

    /// Loads the saved settings. Tests pass their own throwaway `UserDefaults` suite.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        units = defaults.string(forKey: Key.units).flatMap(UnitSystem.init(rawValue:)) ?? .imperial
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? true
        loginItemSetUp = defaults.bool(forKey: Key.loginItemSetUp)
        treadmillID = defaults.string(forKey: Key.treadmillID).flatMap(UUID.init(uuidString:))
        strapID = defaults.string(forKey: Key.strapID).flatMap(UUID.init(uuidString:))
    }
}
