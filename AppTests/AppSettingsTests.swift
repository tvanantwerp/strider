import Foundation
import Testing
import TreadmillCore
@testable import Strider

/// A fresh, empty defaults suite that is deleted when the test ends.
@MainActor private func withThrowawayDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "AppSettingsTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

@Test @MainActor func settingsDefaults() {
    withThrowawayDefaults { defaults in
        let settings = AppSettings(defaults: defaults)
        #expect(settings.units == .imperial)
        #expect(settings.launchAtLogin == true)
        #expect(settings.loginItemSetUp == false)
        #expect(settings.treadmill == nil)
        #expect(settings.heartRateMonitor == nil)
        #expect(settings.age == nil)
        #expect(settings.maxHeartRate == nil)
        #expect(settings.restingHeartRate == nil)
    }
}

@Test @MainActor func settingsPersistAcrossInstances() {
    withThrowawayDefaults { defaults in
        let treadmill = UUID()
        let strap = UUID()
        let first = AppSettings(defaults: defaults)
        first.units = .metric
        first.launchAtLogin = false
        first.loginItemSetUp = true
        first.treadmill = SavedDevice(id: treadmill, name: "KS-AP-MC11")
        first.heartRateMonitor = SavedDevice(id: strap, name: "HRMPro+:123456")
        first.age = 35
        first.maxHeartRate = 190
        first.restingHeartRate = 58

        let second = AppSettings(defaults: defaults)
        #expect(second.units == .metric)
        #expect(second.launchAtLogin == false)
        #expect(second.loginItemSetUp == true)
        #expect(second.treadmill == SavedDevice(id: treadmill, name: "KS-AP-MC11"))
        #expect(second.heartRateMonitor == SavedDevice(id: strap, name: "HRMPro+:123456"))
        #expect(second.age == 35)
        #expect(second.maxHeartRate == 190)
        #expect(second.restingHeartRate == 58)
    }
}

@Test @MainActor func clearingSavedDevicesPersists() {
    withThrowawayDefaults { defaults in
        let first = AppSettings(defaults: defaults)
        first.treadmill = SavedDevice(id: UUID(), name: "KS-AP-MC11")
        first.heartRateMonitor = SavedDevice(id: UUID(), name: "HRMPro+:123456")
        first.treadmill = nil
        first.heartRateMonitor = nil

        let second = AppSettings(defaults: defaults)
        #expect(second.treadmill == nil)
        #expect(second.heartRateMonitor == nil)
        #expect(defaults.string(forKey: "treadmillName") == nil)
        #expect(defaults.string(forKey: "strapName") == nil)
    }
}

@Test @MainActor func devicesSavedBeforeNamesStillLoad() {
    withThrowawayDefaults { defaults in
        let treadmill = UUID(), strap = UUID()
        defaults.set(treadmill.uuidString, forKey: "treadmillID")
        defaults.set(strap.uuidString, forKey: "strapID")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.treadmill == SavedDevice(id: treadmill, name: nil))
        #expect(settings.heartRateMonitor == SavedDevice(id: strap, name: nil))
    }
}

@Test @MainActor func aSavedNameWithoutAnIDIsIgnored() {
    withThrowawayDefaults { defaults in
        defaults.set("KS-AP-MC11", forKey: "treadmillName")
        #expect(AppSettings(defaults: defaults).treadmill == nil)
    }
}

@Test @MainActor func devicesCanBeReadAndSetByKind() {
    withThrowawayDefaults { defaults in
        let settings = AppSettings(defaults: defaults)
        let device = SavedDevice(id: UUID(), name: "Chest Strap")
        settings[device: .heartRateMonitor] = device
        #expect(settings.heartRateMonitor == device)
        #expect(settings[device: .treadmill] == nil)
    }
}

@Test @MainActor func settingsThatDontSaveStartFromSavedValuesAndLeaveThemAlone() {
    withThrowawayDefaults { defaults in
        defaults.set("metric", forKey: "units")
        let settings = AppSettings(defaults: defaults, savesChanges: false)
        #expect(settings.units == .metric)
        settings.units = .imperial
        settings.treadmill = SavedDevice(id: UUID(), name: "KS-AP-MC11")
        settings.age = 40
        #expect(settings.units == .imperial)
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.units == .metric)
        #expect(reloaded.treadmill == nil)
        #expect(reloaded.age == nil)
    }
}

@Test @MainActor func clearingHeartRateDetailsPersists() {
    withThrowawayDefaults { defaults in
        let first = AppSettings(defaults: defaults)
        first.age = 35
        first.maxHeartRate = 190
        first.restingHeartRate = 58
        first.age = nil
        first.maxHeartRate = nil
        first.restingHeartRate = nil

        let second = AppSettings(defaults: defaults)
        #expect(second.age == nil)
        #expect(second.maxHeartRate == nil)
        #expect(second.restingHeartRate == nil)
    }
}
