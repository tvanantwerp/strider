import AppKit
import Foundation
import SwiftData
import Testing
import TreadmillCore
@testable import Strider

private extension Data {
    /// Builds bytes from a hex string such as "84249001".
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}

// MARK: The pretend devices

/// A started simulated link that only moves when the test calls `advance()`, with the strap wanted.
@MainActor private func startedLink(strapSendsSteps: Bool = true) -> SimulatedLink {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, strapSendsSteps: strapSendsSteps)
    link.start()
    link.setStrapWanted(true)
    return link
}

@Test @MainActor func pretendTreadmillDescribesItselfLikeTheMC11() throws {
    let details = try #require(startedLink().details(of: .treadmill))
    #expect(details.name == "KS-AP-MC11")
    #expect(details.latestReceived(from: "2AD4") == Data(hex: "6400b0040a00"))
    #expect(details.latestReceived(from: "2ACC") == Data(hex: "4412000001000000"))
    #expect(details.services.map(\.uuid).contains("1826"))
    for characteristic in ["2ACC", "2ACD", "2AD4", "2AD9", "2ADA"] {
        #expect(details.offers(characteristic))
    }
}

@Test @MainActor func pretendTreadmillMessagesMatchItsReadings() throws {
    let link = startedLink()
    var readings: [TreadmillReading] = []
    link.onEvent = { if case .reading(let reading) = $0 { readings.append(reading) } }
    for _ in 0..<20 { link.advance() }
    let details = try #require(link.details(of: .treadmill))
    let bytes = try #require(details.latestReceived(from: "2ACD"))
    #expect(try TreadmillDataParser.parse(bytes) == readings.last)
    #expect(details.messages["2ACD"]?.all.count == DeviceDetails.messagesKept)
}

@Test @MainActor func pretendTreadmillWithoutStepsSendsNoStepField() throws {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, treadmillSendsSteps: false)
    link.start()
    link.advance()
    let bytes = try #require(link.details(of: .treadmill)?.latestReceived(from: "2ACD"))
    #expect(try TreadmillDataParser.parse(bytes).steps == nil)
}

@Test @MainActor func pretendCommandsAndTheirRepliesAreKept() async throws {
    let link = startedLink()
    try await link.send(.requestControl)
    try await link.send(.setSpeed(hundredthsKmh: 480))
    let details = try #require(link.details(of: .treadmill))
    #expect(details.messages["2AD9"]?.all == [
        LoggedMessage(.sent, Data(hex: "00")),
        LoggedMessage(.received, Data(hex: "800001")),
        LoggedMessage(.sent, Data(hex: "02e001")),
        LoggedMessage(.received, Data(hex: "800201")),
    ])
    #expect(details.latestReceived(from: "2ADA") == Data(hex: "05e001"))
}

@Test @MainActor func pretendCommandThatFailsItsOwnCheckIsNotSent() async throws {
    let link = startedLink()
    await #expect(throws: LinkError.invalidSpeed) { try await link.send(.setSpeed(hundredthsKmh: 5000)) }
    #expect(link.details(of: .treadmill)?.messages["2AD9"] == nil)
}

@Test @MainActor func pretendDevicesSayWhetherBluetoothIsConnected() throws {
    let link = startedLink()
    #expect(link.details(of: .treadmill)?.isBluetoothConnected == true)
    #expect(link.details(of: .heartRateMonitor)?.isBluetoothConnected == true)
    link.setStrapWanted(false)
    #expect(link.details(of: .heartRateMonitor)?.isBluetoothConnected == false)
    link.setStrapWanted(true)
    #expect(link.details(of: .heartRateMonitor)?.isBluetoothConnected == true)
}

@Test @MainActor func pretendStopIsSentAsAStatusMessage() throws {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, stopAfterSeconds: 1)
    link.start()
    link.advance()
    link.advance()
    #expect(link.details(of: .treadmill)?.latestReceived(from: "2ADA") == Data(hex: "0201"))
}

@Test @MainActor func pretendStrapMessagesMatchItsHeartRate() throws {
    let link = startedLink()
    var heartRates: [Int] = []
    link.onEvent = { if case .heartRate(let bpm) = $0 { heartRates.append(bpm) } }
    link.advance()
    let details = try #require(link.details(of: .heartRateMonitor))
    #expect(details.name == "HRMPro+:123456")
    let bytes = try #require(details.latestReceived(from: "2A37"))
    #expect(try StrapParser.heartRateMeasurement(bytes) == HeartRateMeasurement(beatsPerMinute: heartRates[0], sensorContact: true))
    #expect(details.offers("2A53"))
    #expect(try StrapParser.cadence(#require(details.latestReceived(from: "2A53"))).cadencePerMinute == 49)
}

@Test @MainActor func pretendStrapWithoutStepsOffersNoCadence() throws {
    let link = startedLink(strapSendsSteps: false)
    link.advance()
    let details = try #require(link.details(of: .heartRateMonitor))
    #expect(!details.offers("2A53"))
    #expect(details.messages["2A53"] == nil)
}

@Test @MainActor func pretendDetailsFollowTheChosenDevice() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, treadmillID: nil, heartRateMonitorID: nil)
    link.start()
    #expect(link.details(of: .treadmill) == nil)
    #expect(link.details(of: .heartRateMonitor) == nil)
    link.useDevice(.treadmill, id: SimulatedLink.pretendDevices(.treadmill)[1].id)
    #expect(link.details(of: .treadmill)?.name == "Office Treadmill")
    link.forgetDevice(.treadmill)
    #expect(link.details(of: .treadmill) == nil)
}

@Test @MainActor func pretendStrapIsUnknownUntilItFirstConnects() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero)
    link.start()
    #expect(link.details(of: .heartRateMonitor) == nil)
    link.setStrapWanted(true)
    link.setStrapWanted(false)
    // What was learned while it was connected stays for the report.
    #expect(link.details(of: .heartRateMonitor)?.name == "HRMPro+:123456")
}

// MARK: The text the app copies

@MainActor private func makeState(link: DeviceLink, treadmill: SavedDevice?, heartRateMonitor: SavedDevice?) -> AppState {
    let settings = AppSettings(defaults: UserDefaults(suiteName: "DeviceInfoTests-\(UUID().uuidString)")!, savesChanges: false)
    settings.treadmill = treadmill
    settings.heartRateMonitor = heartRateMonitor
    let recorder = WalkRecorder(context: ModelContext(WalkRecorder.makeContainer(inMemory: true)))
    return AppState(link: link, recorder: recorder, settings: settings)
}

@Test @MainActor func deviceInfoUsesTheLinksDetailsAndTheChosenDevices() {
    let fake = FakeLink()
    var details = DeviceDetails(name: "Some Treadmill")
    details.setServices(["1826"])
    details.noteReceived(Data(hex: "6400b0040a00"), from: "2AD4")
    fake.details[.treadmill] = details
    let treadmillID = UUID()
    let state = makeState(
        link: fake,
        treadmill: SavedDevice(id: treadmillID, name: "Some Treadmill"),
        heartRateMonitor: SavedDevice(id: UUID(), name: "Chest Strap")
    )
    fake.emit(.treadmillConnected)

    let text = state.deviceInfoText(appVersion: "Version 1.1 (build 12)", systemVersion: "Version 26.2 (Build 25C56)")

    #expect(text.hasPrefix("Strider: Version 1.1 (build 12)\nmacOS: Version 26.2 (Build 25C56)\n\n"))
    #expect(text.contains("Treadmill: Some Treadmill, connected\n  Speed range: 1.00 to 12.00 km/h"))
    #expect(text.contains("Heart rate monitor: Chest Strap, not connected\n"))
    #expect(!text.contains("pretend"))
    // The Mac's Bluetooth ID for a device is left out.
    #expect(!text.contains(treadmillID.uuidString))
}

@Test @MainActor func deviceInfoFromASimulatedRunSaysTheDevicesArePretend() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero)
    let first = SimulatedLink.pretendDevices(.treadmill)[0]
    let state = makeState(link: link, treadmill: SavedDevice(id: first.id, name: first.name), heartRateMonitor: nil)
    let text = state.deviceInfoText(appVersion: "1.1", systemVersion: "26.2")
    #expect(text.contains("These are pretend devices"))
    #expect(text.contains("Treadmill: KS-AP-MC11, connected"))
    #expect(!text.contains(first.id.uuidString))
}

@Test @MainActor func copyDeviceInfoWordsAreClear() {
    #expect(DeviceText.copyInfoButton == "Copy Device Info")
    let detail = DeviceText.copyInfoDetail(copied: false)
    // It says plainly that device names, readings and heart rate are included.
    #expect(detail.contains("device names"))
    #expect(detail.contains("readings"))
    #expect(detail.contains("heart rate"))
    #expect(detail.contains("Not your walk history or settings."))
    #expect(DeviceText.copyInfoDetail(copied: true).hasPrefix("Copied."))
}
