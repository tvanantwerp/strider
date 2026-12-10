import Foundation
import Testing
@testable import TreadmillCore

@Test func treadmillsAreFoundByTheFitnessMachineService() {
    #expect(DeviceKind.treadmill.matches(name: "Any Treadmill", advertisedServices: ["1826"]))
    #expect(DeviceKind.treadmill.matches(name: nil, advertisedServices: ["180A", "1826"]))
}
@Test func theMC11IsFoundByNameAlone() {
    #expect(DeviceKind.treadmill.matches(name: "KS-AP-MC11", advertisedServices: []))
    #expect(!DeviceKind.treadmill.matches(name: "KS-AP-MC11X", advertisedServices: []))
    #expect(!DeviceKind.heartRateMonitor.matches(name: "KS-AP-MC11", advertisedServices: []))
}
@Test func heartRateMonitorsAreFoundByTheHeartRateService() {
    #expect(DeviceKind.heartRateMonitor.matches(name: "HRMPro+:123456", advertisedServices: ["180D"]))
    #expect(!DeviceKind.heartRateMonitor.matches(name: "HRMPro+:123456", advertisedServices: []))
    #expect(!DeviceKind.treadmill.matches(name: "HRMPro+:123456", advertisedServices: ["180D"]))
}
@Test func longAndLowercaseServiceIDsCountToo() {
    #expect(DeviceKind.treadmill.matches(name: nil, advertisedServices: ["00001826-0000-1000-8000-00805F9B34FB"]))
    #expect(DeviceKind.heartRateMonitor.matches(name: nil, advertisedServices: ["180d"]))
}
@Test func otherDevicesAreNotListed() {
    for kind in DeviceKind.allCases {
        #expect(!kind.matches(name: "Headphones", advertisedServices: ["110B"]))
    }
}
@Test func signalStrengthBands() {
    #expect(SignalStrength(rssi: -40) == .strong)
    #expect(SignalStrength(rssi: -60) == .strong)
    #expect(SignalStrength(rssi: -61) == .fair)
    #expect(SignalStrength(rssi: -75) == .fair)
    #expect(SignalStrength(rssi: -76) == .weak)
    #expect(SignalStrength(rssi: 0) == .unknown)
    #expect(SignalStrength(rssi: 127) == .unknown)
}
@Test func eachDeviceIsListedOnce() {
    var list = FoundDeviceList(); let a = UUID()
    list.saw(id: a, name: "KS-AP-MC11", rssi: -80)
    list.saw(id: a, name: "KS-AP-MC11", rssi: -50)
    #expect(list.devices == [FoundDevice(id: a, name: "KS-AP-MC11", signal: .strong)])
}
@Test func strongerSignalsComeFirst() {
    var list = FoundDeviceList(); let weak = UUID(), fair = UUID(), strong = UUID()
    list.saw(id: weak, name: "C", rssi: -90)
    list.saw(id: fair, name: "B", rssi: -70)
    list.saw(id: strong, name: "A", rssi: -50)
    #expect(list.devices.map(\.id) == [strong, fair, weak])
}
@Test func sameStrengthIsSortedByNameWithUnnamedLast() {
    var list = FoundDeviceList(); let b = UUID(), a = UUID(), unnamed = UUID()
    list.saw(id: unnamed, name: nil, rssi: -50)
    list.saw(id: b, name: "b treadmill", rssi: -55)
    list.saw(id: a, name: "A treadmill", rssi: -58)
    #expect(list.devices.map(\.id) == [a, b, unnamed])
}
@Test func smallSignalChangesDoNotReorder() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID()
    list.saw(id: a, name: "A", rssi: -59)
    list.saw(id: b, name: "B", rssi: -55)
    list.saw(id: b, name: "B", rssi: -41)
    #expect(list.devices.map(\.id) == [a, b])
}
@Test func unknownSignalKeepsTheLastReading() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID()
    list.saw(id: a, name: "A", rssi: -55)
    list.saw(id: a, name: "A", rssi: 127)
    list.saw(id: b, name: "B", rssi: 127)
    #expect(list.devices.map(\.signal) == [.strong, .unknown])
}
@Test func aLaterNameFillsInButNeverBlanksOne() {
    var list = FoundDeviceList(); let a = UUID(), b = UUID()
    list.saw(id: a, name: nil, rssi: -55)
    list.saw(id: a, name: "HRMPro+:123456", rssi: -55)
    list.saw(id: b, name: "Chest Strap", rssi: -55)
    list.saw(id: b, name: "", rssi: -55)
    list.saw(id: b, name: nil, rssi: -55)
    #expect(list.devices.map(\.name) == ["Chest Strap", "HRMPro+:123456"])
}
