import Foundation
import KeyboardShortcuts
import SwiftData
import Testing
import TreadmillCore
@testable import Strider

// MARK: Shortcuts

@Test func shortcutDefaults() {
    #expect(KeyboardShortcuts.Name.speedUp.initialShortcut == .init(.upArrow, modifiers: [.control, .option]))
    #expect(KeyboardShortcuts.Name.speedDown.initialShortcut == .init(.downArrow, modifiers: [.control, .option]))
    #expect(KeyboardShortcuts.Name.pauseResume.initialShortcut == .init(.period, modifiers: [.control, .option]))
    #expect(KeyboardShortcuts.Name.startWalk.initialShortcut == nil)
}

@Test func shortcutNamesAreDistinct() {
    let names: [KeyboardShortcuts.Name] = [.speedUp, .speedDown, .pauseResume, .startWalk]
    #expect(Set(names.map(\.rawValue)).count == 4)
}

// MARK: Launch at login

/// A login item that only remembers what it was asked to do.
@MainActor private final class FakeLoginItem: LoginItemService {
    var isRegistered = false
    var calls: [String] = []
    var failNext = false

    struct Failure: Error {}

    func register() throws {
        calls.append("register")
        if failNext { failNext = false; throw Failure() }
        isRegistered = true
    }

    func unregister() throws {
        calls.append("unregister")
        if failNext { failNext = false; throw Failure() }
        isRegistered = false
    }
}

/// Settings backed by a fresh, empty defaults suite that is deleted when the test ends.
@MainActor private func withSettings(_ body: (AppSettings) throws -> Void) rethrows {
    let name = "SettingsTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(AppSettings(defaults: defaults))
}

@Test @MainActor func firstLaunchRegistersWhenTheSettingIsOn() {
    withSettings { settings in
        let item = FakeLoginItem()
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls == ["register"])
        #expect(settings.launchAtLogin == true)
        #expect(settings.loginItemSetUp == true)
    }
}

@Test @MainActor func firstLaunchDoesNotRegisterAgainWhenAlreadyRegistered() {
    withSettings { settings in
        let item = FakeLoginItem()
        item.isRegistered = true
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls.isEmpty)
        #expect(settings.loginItemSetUp == true)
    }
}

@Test @MainActor func firstLaunchLeavesTheLoginItemAloneWhenTheSettingIsOff() {
    withSettings { settings in
        settings.launchAtLogin = false
        let item = FakeLoginItem()
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls.isEmpty)
        #expect(settings.launchAtLogin == false)
    }
}

@Test @MainActor func aFailedFirstRegisterTurnsTheSettingOff() {
    withSettings { settings in
        let item = FakeLoginItem()
        item.failNext = true
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls == ["register"])
        #expect(settings.launchAtLogin == false)
    }
}

@Test @MainActor func laterLaunchDoesNotReAddARemovedLoginItem() {
    withSettings { settings in
        settings.loginItemSetUp = true
        let item = FakeLoginItem()
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls.isEmpty)
        #expect(settings.launchAtLogin == false)
    }
}

@Test @MainActor func laterLaunchTurnsTheSettingOnWhenTheLoginItemIsThere() {
    withSettings { settings in
        settings.loginItemSetUp = true
        settings.launchAtLogin = false
        let item = FakeLoginItem()
        item.isRegistered = true
        LaunchAtLogin(settings: settings, service: item).setUpAtLaunch()
        #expect(item.calls.isEmpty)
        #expect(settings.launchAtLogin == true)
    }
}

@Test @MainActor func refreshFollowsTheRealLoginItem() {
    withSettings { settings in
        let item = FakeLoginItem()
        let launch = LaunchAtLogin(settings: settings, service: item)
        launch.refresh()
        #expect(settings.launchAtLogin == false)
        item.isRegistered = true
        launch.refresh()
        #expect(settings.launchAtLogin == true)
        #expect(item.calls.isEmpty)
    }
}

@Test @MainActor func togglingRegistersAndUnregisters() {
    withSettings { settings in
        let item = FakeLoginItem()
        let launch = LaunchAtLogin(settings: settings, service: item)
        launch.set(false)
        #expect(settings.launchAtLogin == false)
        launch.set(true)
        #expect(settings.launchAtLogin == true)
        #expect(item.calls == ["unregister", "register"])
    }
}

@Test @MainActor func aFailedRegisterTurnsTheSettingBackOff() {
    withSettings { settings in
        settings.launchAtLogin = false
        let item = FakeLoginItem()
        item.failNext = true
        LaunchAtLogin(settings: settings, service: item).set(true)
        #expect(item.calls == ["register"])
        #expect(settings.launchAtLogin == false)
    }
}

@Test @MainActor func withoutALoginItemNothingChanges() {
    withSettings { settings in
        let launch = LaunchAtLogin(settings: settings, service: nil)
        #expect(launch.canChange == false)
        launch.setUpAtLaunch()
        launch.refresh()
        launch.set(false)
        #expect(settings.launchAtLogin == true)
        #expect(settings.loginItemSetUp == false)
    }
}

// MARK: Heart rate zones

@Test @MainActor func heartRateZonesFollowTheSettings() {
    withSettings { settings in
        #expect(settings.heartRateZones == HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil))
        settings.age = 30
        #expect(settings.heartRateZones.maxHeartRate == 187)
        settings.maxHeartRate = 195
        settings.restingHeartRate = 55
        #expect(settings.heartRateZones == HeartRateZones(age: 30, maxHeartRate: 195, restingHeartRate: 55))
    }
}

@Test func heartRateZonesDescribeWhereTheMaxCameFrom() {
    #expect(HeartRateZones(age: nil, maxHeartRate: nil, restingHeartRate: nil).settingsSummary
        == "Using a max heart rate of 180 bpm, estimated for a 40-year-old. Enter your age or max heart rate for zones that fit you.")
    #expect(HeartRateZones(age: 30, maxHeartRate: nil, restingHeartRate: nil).settingsSummary
        == "Using a max heart rate of 187 bpm, estimated from your age.")
    #expect(HeartRateZones(age: nil, maxHeartRate: 190, restingHeartRate: 60).settingsSummary
        == "Using your max heart rate of 190 bpm and your resting heart rate of 60 bpm.")
}

// MARK: Export

private let t0 = Date(timeIntervalSince1970: 1_000_000)

/// A folder under the temporary directory that is deleted when the test ends.
private func withTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "SettingsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// A finished walk with `sampleCount` samples, saved in `context`.
@MainActor private func makeWalk(startedAt: Date, distance: Int, sampleCount: Int, active: Bool = false, in context: ModelContext) -> Walk {
    let walk = Walk(startedAt: startedAt)
    walk.distanceMeters = distance
    walk.movingSeconds = 600
    walk.isActive = active
    context.insert(walk)
    for i in 0..<sampleCount {
        let record = WalkSampleRecord(WalkSample(at: startedAt + Double(i), speedHundredthsKmh: 400, distanceMeters: i,
                                                 treadmillSteps: i * 2, heartRate: 90, cadence: nil))
        context.insert(record)
        record.walk = walk
    }
    return walk
}

@Test @MainActor func exportWritesBothFilesWithTheExactHeaders() throws {
    let context = ModelContext(WalkRecorder.makeContainer(inMemory: true))
    let walks = [
        makeWalk(startedAt: t0 + 3600, distance: 2000, sampleCount: 2, in: context),
        makeWalk(startedAt: t0, distance: 1000, sampleCount: 3, in: context),
    ]
    try withTemporaryFolder { folder in
        try WalkExport.write(walks, units: .imperial, to: folder)

        let walksCSV = try String(contentsOf: folder.appending(path: "walks.csv"), encoding: .utf8)
        let samplesCSV = try String(contentsOf: folder.appending(path: "samples.csv"), encoding: .utf8)
        #expect(walksCSV.hasPrefix("start,moving_time_s,distance_mi,steps,treadmill_steps,strap_steps,avg_hr,max_hr,kcal\n"))
        #expect(samplesCSV.hasPrefix("walk_start,time,speed_kmh,distance_m,treadmill_steps,heart_rate,cadence\n"))
        // Oldest walk first, so the rows read in the order the walks happened.
        #expect(walksCSV == CSVExporter.walks([walks[1].row, walks[0].row], units: .imperial))
        #expect(samplesCSV.split(separator: "\n").count == 1 + 5)
    }
}

@Test @MainActor func exportUsesTheChosenUnits() throws {
    let context = ModelContext(WalkRecorder.makeContainer(inMemory: true))
    let walks = [makeWalk(startedAt: t0, distance: 1000, sampleCount: 0, in: context)]
    try withTemporaryFolder { folder in
        try WalkExport.write(walks, units: .metric, to: folder)
        let walksCSV = try String(contentsOf: folder.appending(path: "walks.csv"), encoding: .utf8)
        #expect(walksCSV.hasPrefix("start,moving_time_s,distance_km,"))
        #expect(walksCSV.contains(",1.00,"))
    }
}

@Test @MainActor func exportLeavesOutTheWalkInProgress() throws {
    let context = ModelContext(WalkRecorder.makeContainer(inMemory: true))
    let walks = [
        makeWalk(startedAt: t0 + 3600, distance: 500, sampleCount: 4, active: true, in: context),
        makeWalk(startedAt: t0, distance: 1000, sampleCount: 1, in: context),
    ]
    try withTemporaryFolder { folder in
        try WalkExport.write(walks, units: .imperial, to: folder)
        let walksCSV = try String(contentsOf: folder.appending(path: "walks.csv"), encoding: .utf8)
        let samplesCSV = try String(contentsOf: folder.appending(path: "samples.csv"), encoding: .utf8)
        #expect(walksCSV.split(separator: "\n").count == 2)
        #expect(samplesCSV.split(separator: "\n").count == 2)
    }
}

@Test @MainActor func exportReplacesEarlierFiles() throws {
    let context = ModelContext(WalkRecorder.makeContainer(inMemory: true))
    try withTemporaryFolder { folder in
        try "old".write(to: folder.appending(path: "walks.csv"), atomically: true, encoding: .utf8)
        try WalkExport.write([makeWalk(startedAt: t0, distance: 1000, sampleCount: 0, in: context)], units: .imperial, to: folder)
        let walksCSV = try String(contentsOf: folder.appending(path: "walks.csv"), encoding: .utf8)
        #expect(walksCSV.hasPrefix("start,"))
    }
}

// MARK: Forget devices

@Test @MainActor func forgettingADeviceClearsItAndTellsTheLink() {
    let fake = FakeLink()
    let settings = AppSettings(defaults: UserDefaults(suiteName: "SettingsTests-\(UUID().uuidString)")!, savesChanges: false)
    let monitor = SavedDevice(id: UUID(), name: "HRMPro+:123456")
    settings.treadmill = SavedDevice(id: UUID(), name: "KS-AP-MC11")
    settings.heartRateMonitor = monitor
    let container = WalkRecorder.makeContainer(inMemory: true)
    let state = AppState(link: fake, recorder: WalkRecorder(context: container.mainContext), settings: settings)
    state.forget(.treadmill)
    #expect(settings.treadmill == nil)
    #expect(settings.heartRateMonitor == monitor)
    #expect(fake.forgotten == [.treadmill])
    #expect(fake.sent == [])
}

@Test @MainActor func forgettingTheHeartRateMonitorClearsOnlyItAndTellsTheLink() {
    let fake = FakeLink()
    let settings = AppSettings(defaults: UserDefaults(suiteName: "SettingsTests-\(UUID().uuidString)")!, savesChanges: false)
    let treadmill = SavedDevice(id: UUID(), name: "KS-AP-MC11")
    settings.treadmill = treadmill
    settings.heartRateMonitor = SavedDevice(id: UUID(), name: "HRMPro+:123456")
    let container = WalkRecorder.makeContainer(inMemory: true)
    let state = AppState(link: fake, recorder: WalkRecorder(context: container.mainContext), settings: settings)
    state.forget(.heartRateMonitor)
    #expect(settings.heartRateMonitor == nil)
    #expect(settings.treadmill == treadmill)
    #expect(fake.forgotten == [.heartRateMonitor])
    #expect(fake.sent == [])
}
