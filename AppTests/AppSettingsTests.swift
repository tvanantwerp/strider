import Foundation
import Testing
import TreadmillCore
@testable import TreadmillController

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
        #expect(settings.treadmillID == nil)
        #expect(settings.strapID == nil)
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
        first.treadmillID = treadmill
        first.strapID = strap
        first.age = 35
        first.maxHeartRate = 190
        first.restingHeartRate = 58

        let second = AppSettings(defaults: defaults)
        #expect(second.units == .metric)
        #expect(second.launchAtLogin == false)
        #expect(second.loginItemSetUp == true)
        #expect(second.treadmillID == treadmill)
        #expect(second.strapID == strap)
        #expect(second.age == 35)
        #expect(second.maxHeartRate == 190)
        #expect(second.restingHeartRate == 58)
    }
}

@Test @MainActor func clearingDeviceIDsPersists() {
    withThrowawayDefaults { defaults in
        let first = AppSettings(defaults: defaults)
        first.treadmillID = UUID()
        first.strapID = UUID()
        first.treadmillID = nil
        first.strapID = nil

        let second = AppSettings(defaults: defaults)
        #expect(second.treadmillID == nil)
        #expect(second.strapID == nil)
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
