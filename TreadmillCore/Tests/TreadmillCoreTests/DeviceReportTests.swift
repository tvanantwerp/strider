import Foundation
import Testing
@testable import TreadmillCore

// MARK: Recent messages

@Test func recentMessagesKeepOnlyTheNewestOldestFirst() {
    var recent = RecentMessages(capacity: 3)
    for byte: UInt8 in 1...5 {
        recent.append(LoggedMessage(.received, Data([byte])))
    }
    #expect(recent.all.map(\.bytes) == [Data([3]), Data([4]), Data([5])])
}

@Test func recentMessagesStartEmptyAndKeepTheDirection() {
    var recent = RecentMessages(capacity: 3)
    #expect(recent.all.isEmpty)
    recent.append(LoggedMessage(.sent, Data(hex: "00")))
    recent.append(LoggedMessage(.received, Data(hex: "800001")))
    #expect(recent.all == [LoggedMessage(.sent, Data(hex: "00")), LoggedMessage(.received, Data(hex: "800001"))])
}

// MARK: Device details

@Test func detailsKeepAFewMessagesForEachCharacteristic() {
    var details = DeviceDetails()
    for byte in 0..<20 {
        details.noteReceived(Data([UInt8(byte)]), from: "2ACD")
    }
    details.noteReceived(Data(hex: "059001"), from: "2ADA")
    #expect(details.messages["2ACD"]?.all.count == DeviceDetails.messagesKept)
    #expect(details.messages["2ACD"]?.all.last?.bytes == Data([19]))
    #expect(details.messages["2ADA"]?.all.count == 1)
}

@Test func detailsTreatLongAndLowercaseStandardIDsAsShortOnes() {
    var details = DeviceDetails()
    details.noteReceived(Data(hex: "6400b0040a00"), from: "00002ad4-0000-1000-8000-00805f9b34fb")
    details.noteSent(Data(hex: "00"), to: "2ad9")
    #expect(details.latestReceived(from: "2AD4") == Data(hex: "6400b0040a00"))
    #expect(details.messages["2AD9"]?.all == [LoggedMessage(.sent, Data(hex: "00"))])
}

@Test func latestReceivedIgnoresWhatWasSent() {
    var details = DeviceDetails()
    details.noteReceived(Data(hex: "800001"), from: "2AD9")
    details.noteSent(Data(hex: "07"), to: "2AD9")
    #expect(details.latestReceived(from: "2AD9") == Data(hex: "800001"))
    #expect(details.latestReceived(from: "2ACD") == nil)
}

@Test func detailsListServicesAndTheirCharacteristicsInOrder() {
    var details = DeviceDetails()
    details.setServices(["1826", "fff0"])
    details.setCharacteristics([
        .init(uuid: "2acd", properties: .notify),
        .init(uuid: "2AD9", properties: [.write, .indicate]),
    ], ofService: "1826")
    #expect(details.services == [
        .init(uuid: "1826", characteristics: [
            .init(uuid: "2ACD", properties: .notify),
            .init(uuid: "2AD9", properties: [.write, .indicate]),
        ]),
        .init(uuid: "FFF0"),
    ])
    #expect(details.offers("2acd"))
    #expect(!details.offers("2AD4"))
}

@Test func findingServicesAgainKeepsTheMessages() {
    var details = DeviceDetails()
    details.setServices(["1826"])
    details.noteReceived(Data(hex: "8424"), from: "2ACD")
    details.setServices(["1826"])
    #expect(details.services == [.init(uuid: "1826")])
    #expect(details.messages["2ACD"]?.all.count == 1)
}

@Test func aServicesCharacteristicsAreUnknownUntilFound() {
    var details = DeviceDetails()
    details.setServices(["1826"])
    #expect(details.service("1826")?.characteristics == nil)
    details.setCharacteristics([], ofService: "1826")
    #expect(details.service("1826")?.characteristics == [])
    #expect(details.service("180D") == nil)
}

@Test func detailsFindACharacteristicOnlyInItsOwnService() {
    var details = DeviceDetails()
    details.setServices(["1826", "FFF0"])
    details.setCharacteristics([.init(uuid: "2AD4", properties: .read)], ofService: "FFF0")
    #expect(details.characteristic("2AD4", inService: "1826") == nil)
    #expect(details.characteristic("2ad4", inService: "fff0") == .init(uuid: "2AD4", properties: .read))
}

@Test func detailsRememberWhyAReadFailedUntilItWorks() {
    var details = DeviceDetails()
    details.noteReadFailed("2ad4", reason: "The request timed out.")
    #expect(details.readProblems["2AD4"] == "The request timed out.")
    details.noteReceived(Data(hex: "6400b0040a00"), from: "2AD4")
    #expect(details.readProblems["2AD4"] == nil)
}

@Test func detailsRememberWhyServicesCouldNotBeListedUntilTheyAre() {
    var details = DeviceDetails()
    details.noteServicesFailed("The device disconnected.")
    #expect(details.servicesProblem == "The device disconnected.")
    details.setServices(["1826"])
    #expect(details.servicesProblem == nil)
    details.noteCharacteristicsFailed(ofService: "1826", reason: "Not allowed.")
    #expect(details.service("1826")?.problem == "Not allowed.")
    details.setCharacteristics([], ofService: "1826")
    #expect(details.service("1826")?.problem == nil)
}

@Test func characteristicPropertiesInWords() {
    #expect(CharacteristicProperties([.read, .notify]).words == ["read", "notify"])
    #expect(CharacteristicProperties([.write, .writeWithoutReply, .indicate]).words == ["write without reply", "write", "indicate"])
    #expect(CharacteristicProperties(rawValue: 0).words == [])
    // The same bits as the Bluetooth standard and CoreBluetooth use.
    #expect(CharacteristicProperties(rawValue: 0x12) == [.read, .notify])
}

// MARK: Features

@Test func decodesTheMC11Features() throws {
    let features = try MachineFeatures.parse(Data(hex: "4412000001000000"))
    #expect(features.readings == ["total distance", "step count", "calories", "elapsed time"])
    #expect(features.targets == ["speed"])
}

@Test func decodesEveryNamedFeature() throws {
    let features = try MachineFeatures.parse(Data(hex: "ffff0100ffff0100"))
    #expect(features.readings.count == 17)
    #expect(features.targets.count == 17)
    #expect(features.readings.first == "average speed" && features.targets.last == "cadence")
}

@Test func shortFeaturesThrow() {
    #expect(throws: ProtocolError.self) { try MachineFeatures.parse(Data(hex: "44120000")) }
}

// MARK: The report

private func mc11Details() -> DeviceDetails {
    var details = DeviceDetails(name: "KS-AP-MC11")
    details.setServices(["1826", "FFF0"])
    details.setCharacteristics([
        .init(uuid: "2ACC", properties: .read),
        .init(uuid: "2ACD", properties: .notify),
        .init(uuid: "2AD4", properties: .read),
        .init(uuid: "2AD9", properties: [.write, .indicate]),
    ], ofService: "1826")
    details.setCharacteristics([.init(uuid: "FFF1", properties: .notify)], ofService: "FFF0")
    details.noteReceived(Data(hex: "4412000001000000"), from: "2ACC")
    details.noteReceived(Data(hex: "6400b0040a00"), from: "2AD4")
    details.noteReceived(Data(hex: "84249001a01e003402000000941bcd2d00"), from: "2ACD")
    details.noteSent(Data(hex: "00"), to: "2AD9")
    details.noteReceived(Data(hex: "800001"), from: "2AD9")
    return details
}

private func strapDetails() -> DeviceDetails {
    var details = DeviceDetails(name: "HRMPro+:123456")
    details.setServices(["180D"])
    details.setCharacteristics([.init(uuid: "2A37", properties: .notify)], ofService: "180D")
    details.noteReceived(Data(hex: "065c"), from: "2A37")
    return details
}

@Test func reportForAConnectedTreadmillAndStrap() {
    let text = DeviceReport.text(
        appVersion: "Version 1.1 (build 12)",
        systemVersion: "Version 26.2 (Build 25C56)",
        isPretend: false,
        devices: [
            .init(kind: .treadmill, chosenName: "KS-AP-MC11", isChosen: true, isConnected: true, details: mc11Details()),
            .init(kind: .heartRateMonitor, chosenName: "HRMPro+:123456", isChosen: true, isConnected: true, details: strapDetails()),
        ]
    )
    #expect(text == """
    Strider: Version 1.1 (build 12)
    macOS: Version 26.2 (Build 25C56)

    Treadmill: KS-AP-MC11, connected
      Speed range: 1.00 to 12.00 km/h, in steps of 0.10 km/h (6400b0040a00)
      Features: 4412000001000000
        Reports: total distance, step count, calories, elapsed time
        Accepts a target for: speed
      Services, with the last few messages from each, oldest first:
        1826 Fitness Machine
          2ACC Fitness Machine Feature (read)
            received 4412000001000000
          2ACD Treadmill Data (notify)
            received 84249001a01e003402000000941bcd2d00
          2AD4 Supported Speed Range (read)
            received 6400b0040a00
          2AD9 Fitness Machine Control Point (write, indicate)
            sent     00
            received 800001
        FFF0
          FFF1 (notify)

    Heart rate monitor: HRMPro+:123456, connected
      Services, with the last few messages from each, oldest first:
        180D Heart Rate
          2A37 Heart Rate Measurement (notify)
            received 065c

    """)
}

@Test func reportWithNothingChosen() {
    let text = DeviceReport.text(
        appVersion: "Version 1.1 (build 12)",
        systemVersion: "Version 26.2 (Build 25C56)",
        isPretend: false,
        devices: [
            .init(kind: .treadmill, chosenName: nil, isChosen: false, isConnected: false, details: nil),
            .init(kind: .heartRateMonitor, chosenName: nil, isChosen: false, isConnected: false, details: nil),
        ]
    )
    #expect(text == """
    Strider: Version 1.1 (build 12)
    macOS: Version 26.2 (Build 25C56)

    Treadmill: none chosen

    Heart rate monitor: none chosen

    """)
}

@Test func reportForADeviceThatHasNotConnectedYet() {
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .heartRateMonitor, chosenName: nil, isChosen: true, isConnected: false, details: nil)]
    )
    #expect(text.contains("Heart rate monitor: no name, not connected\n  Nothing more is known until it connects.\n"))
}

@Test func reportForADeviceThatDroppedSaysTheDetailsAreOld() {
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .heartRateMonitor, chosenName: "Chest Strap", isChosen: true, isConnected: false, details: strapDetails())]
    )
    // The name the device gave over Bluetooth wins over the saved one.
    #expect(text.contains("Heart rate monitor: HRMPro+:123456, not connected. These details are from when it was last connected.\n"))
    #expect(text.contains("received 065c"))
}

@Test func reportSaysWhatTheTreadmillDoesNotOffer() {
    var details = DeviceDetails(name: "Basic Treadmill")
    details.setServices(["1826"])
    details.setCharacteristics([.init(uuid: "2ACD", properties: .notify)], ofService: "1826")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: not offered\n  Features: not offered\n"))
}

@Test func reportSaysNotOfferedWhenThereIsNoFitnessMachineService() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.setServices(["FFF0"])
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: not offered\n  Features: not offered\n"))
}

@Test func reportOnlyUsesTheFitnessMachineServicesOwnValues() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.setServices(["1826", "FFF0"])
    details.setCharacteristics([.init(uuid: "2ACD", properties: .notify)], ofService: "1826")
    details.setCharacteristics([
        .init(uuid: "2ACC", properties: .read), .init(uuid: "2AD4", properties: .read),
    ], ofService: "FFF0")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: not offered\n  Features: not offered\n"))
}

@Test func reportDoesNotSayNotOfferedBeforeTheCharacteristicsAreFound() {
    var details = DeviceDetails(name: "Slow Treadmill")
    details.setServices(["1826"])
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: false, details: details)]
    )
    #expect(text.contains("  Speed range: not read yet\n  Features: not read yet\n"))
    #expect(text.contains("    1826 Fitness Machine\n      still looking for its characteristics\n"))
}

@Test func reportSaysWhenTheTreadmillOffersAValueThatCannotBeRead() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.setServices(["1826"])
    details.setCharacteristics([
        .init(uuid: "2ACC", properties: .notify), .init(uuid: "2AD4", properties: .notify),
    ], ofService: "1826")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: offered, but can't be read\n  Features: offered, but can't be read\n"))
}

@Test func reportSaysWhenAReadFailed() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.setServices(["1826"])
    details.setCharacteristics([
        .init(uuid: "2ACC", properties: .read), .init(uuid: "2AD4", properties: .read),
    ], ofService: "1826")
    details.noteReadFailed("2AD4", reason: "The request timed out.")
    details.noteReadFailed("2ACC", reason: "Reading is not permitted.")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains(
        "  Speed range: could not be read: The request timed out.\n  Features: could not be read: Reading is not permitted.\n"
    ))
}

@Test func reportShowsWhenServicesCouldNotBeListed() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.noteServicesFailed("The device disconnected.")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: unknown, because its services could not be listed\n"))
    #expect(text.contains("  Services could not be listed: The device disconnected.\n"))
    #expect(!text.contains("none found yet"))
}

@Test func reportShowsWhenAServicesCharacteristicsCouldNotBeListed() {
    var details = DeviceDetails(name: "Odd Treadmill")
    details.setServices(["1826"])
    details.noteCharacteristicsFailed(ofService: "1826", reason: "Not allowed.")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: unknown, because the Fitness Machine service's characteristics could not be listed\n"))
    #expect(text.contains("    1826 Fitness Machine\n      could not list its characteristics: Not allowed.\n"))
}

@Test func reportShowsAFailedListingAfterAnEarlierOneWorked() {
    var details = strapDetails()
    details.noteServicesFailed("The device disconnected.")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .heartRateMonitor, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains(
        "  The last try to list services failed: The device disconnected.\n  Services, with the last few messages"
    ))
}

@Test func reportForADeviceWhoseReadingsAreNotOnYet() {
    var details = strapDetails()
    details.isBluetoothConnected = true
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .heartRateMonitor, chosenName: nil, isChosen: true, isConnected: false, details: details)]
    )
    #expect(text.contains("Heart rate monitor: HRMPro+:123456, connecting. Bluetooth is connected, but its readings aren't on yet.\n"))
    #expect(!text.contains("last connected"))
}

@Test func reportSaysWhenTheTreadmillHasNotAnsweredYet() {
    let details = DeviceDetails(name: "Slow Treadmill")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: not read yet\n  Features: not read yet\n"))
    #expect(text.contains("  Services: none found yet\n"))
}

@Test func reportShowsBytesItCannotDecode() {
    var details = DeviceDetails()
    details.setServices(["1826"])
    details.noteReceived(Data(hex: "6400"), from: "2AD4")
    details.noteReceived(Data(hex: "4412"), from: "2ACC")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .treadmill, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Speed range: 6400, too short to read\n  Features: 4412, too short to read\n"))
}

@Test func reportListsMessagesFromCharacteristicsItDidNotFind() {
    var details = DeviceDetails()
    details.noteReceived(Data(hex: "065c"), from: "2A37")
    let text = DeviceReport.text(
        appVersion: "1.1", systemVersion: "26.2", isPretend: false,
        devices: [.init(kind: .heartRateMonitor, chosenName: nil, isChosen: true, isConnected: true, details: details)]
    )
    #expect(text.contains("  Other messages:\n    2A37 Heart Rate Measurement\n      received 065c\n"))
}

@Test func reportSaysWhenTheDevicesArePretend() {
    let text = DeviceReport.text(appVersion: "1.1", systemVersion: "26.2", isPretend: true, devices: [])
    #expect(text.contains("These are pretend devices from a simulated run, not real ones.\n"))
}
