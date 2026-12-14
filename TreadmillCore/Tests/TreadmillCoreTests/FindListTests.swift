import Foundation
import Testing
@testable import TreadmillCore

@Test func eachKindHasTheOtherAsItsOpposite() {
    #expect(DeviceKind.treadmill.other == .heartRateMonitor)
    #expect(DeviceKind.heartRateMonitor.other == .treadmill)
}

@Test func withNothingChosenTheRowsFollowTheFoundList() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID()
    list.saw(id: b, name: "B", rssi: -80)
    list.saw(id: a, name: "A", rssi: -50)
    let rows = list.rows(chosenID: nil, chosenName: nil, otherKindID: nil)
    #expect(rows == [
        FindRow(id: a, name: "A", signal: .strong, status: .available),
        FindRow(id: b, name: "B", signal: .weak, status: .available),
    ])
    #expect(rows.allSatisfy { $0.canBeChosen })
}

@Test func theChosenDeviceGoesFirstWhenSeen() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID(), chosen = UUID()
    list.saw(id: a, name: "A", rssi: -50)
    list.saw(id: chosen, name: "KS-AP-MC11", rssi: -90)
    list.saw(id: b, name: "B", rssi: -70)
    let rows = list.rows(chosenID: chosen, chosenName: "KS-AP-MC11", otherKindID: nil)
    #expect(rows.map(\.id) == [chosen, a, b])
    #expect(rows[0] == FindRow(id: chosen, name: "KS-AP-MC11", signal: .weak, status: .inUse))
    #expect(!rows[0].canBeChosen)
}

@Test func theChosenDeviceIsListedEvenWhenNotSeen() {
    var list = FoundDeviceList(); let a = UUID(), chosen = UUID()
    list.saw(id: a, name: "A", rssi: -50)
    let rows = list.rows(chosenID: chosen, chosenName: "KS-AP-MC11", otherKindID: nil)
    #expect(rows == [
        FindRow(id: chosen, name: "KS-AP-MC11", signal: nil, status: .inUse),
        FindRow(id: a, name: "A", signal: .strong, status: .available),
    ])
}

@Test func theChosenDeviceIsListedWhenNothingIsSeen() {
    let chosen = UUID()
    let rows = FoundDeviceList().rows(chosenID: chosen, chosenName: nil, otherKindID: nil)
    #expect(rows == [FindRow(id: chosen, name: nil, signal: nil, status: .inUse)])
}

@Test func aNameSeenNowFillsInAChosenDeviceSavedWithoutOne() {
    var list = FoundDeviceList(); let chosen = UUID()
    list.saw(id: chosen, name: "HRMPro+:123456", rssi: -50)
    let rows = list.rows(chosenID: chosen, chosenName: nil, otherKindID: nil)
    #expect(rows.map(\.name) == ["HRMPro+:123456"])
}

@Test func theDeviceChosenAsTheOtherKindStaysInPlaceAndCannotBeChosen() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID(), treadmill = UUID()
    list.saw(id: a, name: "A", rssi: -50)
    list.saw(id: treadmill, name: "KS-AP-MC11", rssi: -65)
    list.saw(id: b, name: "B", rssi: -90)
    let rows = list.rows(chosenID: nil, chosenName: nil, otherKindID: treadmill)
    #expect(rows.map(\.id) == [a, treadmill, b])
    #expect(rows[1] == FindRow(id: treadmill, name: "KS-AP-MC11", signal: .fair, status: .chosenAsOtherKind))
    #expect(!rows[1].canBeChosen)
}

@Test func theDeviceChosenAsTheOtherKindIsLeftOutWhenNotSeen() {
    var list = FoundDeviceList(); let a = UUID()
    list.saw(id: a, name: "A", rssi: -50)
    let rows = list.rows(chosenID: nil, chosenName: nil, otherKindID: UUID())
    #expect(rows.map(\.id) == [a])
}

@Test func bothChosenDevicesAreMarkedTogether() {
    var list = FoundDeviceList(); let a = UUID(), monitor = UUID(), treadmill = UUID()
    list.saw(id: treadmill, name: "KS-AP-MC11", rssi: -50)
    list.saw(id: a, name: "A", rssi: -55)
    list.saw(id: monitor, name: "HRMPro+:123456", rssi: -80)
    let rows = list.rows(chosenID: monitor, chosenName: "HRMPro+:123456", otherKindID: treadmill)
    #expect(rows.map(\.id) == [monitor, a, treadmill])
    #expect(rows.map(\.status) == [.inUse, .available, .chosenAsOtherKind])
}

@Test func onlyADeviceChosenAsNeitherKindCanBeChosen() {
    let a = UUID(), chosen = UUID(), other = UUID()
    #expect(FindRow.status(of: a, chosenID: chosen, otherKindID: other) == .available)
    #expect(FindRow.status(of: a, chosenID: nil, otherKindID: nil) == .available)
    #expect(FindRow.status(of: chosen, chosenID: chosen, otherKindID: other) == .inUse)
    #expect(FindRow.status(of: other, chosenID: chosen, otherKindID: other) == .chosenAsOtherKind)
}
