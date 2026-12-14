import Foundation
import Testing
import TreadmillCore
@testable import Strider

private let offText = "Bluetooth is off. Turn it on to connect to the treadmill."
private let notAllowedText = "Strider isn't allowed to use Bluetooth. Allow it in System Settings, under Privacy & Security, Bluetooth."
private let unsupportedText = "This Mac doesn't support Bluetooth Low Energy."
private let noTreadmillText = "No treadmill chosen. Choose one in Settings."
private let notConnectedText = "Treadmill not connected. Make sure it's switched on and nearby."

@Test func bluetoothProblemsAreOnlyTheRealOnes() {
    #expect(BluetoothAvailability.off.problem == offText)
    #expect(BluetoothAvailability.notAllowed.problem == notAllowedText)
    #expect(BluetoothAvailability.unsupported.problem == unsupportedText)
    #expect(BluetoothAvailability.on.problem == nil)
    #expect(BluetoothAvailability.starting.problem == nil)
}

@Test func aBluetoothProblemComesFirst() {
    #expect(DeviceText.connectionNotice(bluetooth: .off, treadmillChosen: false, treadmillConnected: false) == offText)
    #expect(DeviceText.connectionNotice(bluetooth: .notAllowed, treadmillChosen: true, treadmillConnected: false) == notAllowedText)
}

@Test func withBluetoothWorkingTheNoticeIsAboutTheTreadmill() {
    for bluetooth: BluetoothAvailability in [.on, .starting] {
        #expect(DeviceText.connectionNotice(bluetooth: bluetooth, treadmillChosen: false, treadmillConnected: false) == noTreadmillText)
        #expect(DeviceText.connectionNotice(bluetooth: bluetooth, treadmillChosen: true, treadmillConnected: false) == notConnectedText)
        #expect(DeviceText.connectionNotice(bluetooth: bluetooth, treadmillChosen: true, treadmillConnected: true) == nil)
    }
}

@Test func deviceTitles() {
    #expect(DeviceKind.treadmill.title == "Treadmill")
    #expect(DeviceKind.heartRateMonitor.title == "Heart rate monitor")
}

@Test func signalLabels() {
    #expect(SignalStrength.strong.label == "Strong signal")
    #expect(SignalStrength.fair.label == "Fair signal")
    #expect(SignalStrength.weak.label == "Weak signal")
    #expect(SignalStrength.unknown.label == "Signal unknown")
}

@Test func unnamedDevicesSaySo() {
    #expect(FoundDevice(id: UUID(), name: nil, signal: .weak).displayName == "Unnamed device")
    #expect(FoundDevice(id: UUID(), name: "Chest Strap", signal: .weak).displayName == "Chest Strap")
}

@Test func emptyRowsSayWhatToDo() {
    #expect(DeviceText.rowDetail(kind: .treadmill, saved: nil, connected: false)
        == "No treadmill chosen. Switch it on and click Find…")
    #expect(DeviceText.rowDetail(kind: .heartRateMonitor, saved: nil, connected: false)
        == "No heart rate monitor chosen. Put it on and click Find…")
}

@Test func chosenRowsShowTheNameAndConnection() {
    let mc11 = SavedDevice(id: UUID(), name: "KS-AP-MC11")
    let strap = SavedDevice(id: UUID(), name: "HRMPro+:123456")
    #expect(DeviceText.rowDetail(kind: .treadmill, saved: mc11, connected: true) == "KS-AP-MC11 · Connected")
    #expect(DeviceText.rowDetail(kind: .treadmill, saved: mc11, connected: false) == "KS-AP-MC11 · Not connected")
    #expect(DeviceText.rowDetail(kind: .heartRateMonitor, saved: strap, connected: true) == "HRMPro+:123456 · Connected")
    #expect(DeviceText.rowDetail(kind: .heartRateMonitor, saved: strap, connected: false) == "HRMPro+:123456 · Connects during a walk")
}

@Test func rowsWithoutASavedNameStillReadWell() {
    #expect(DeviceText.rowDetail(kind: .treadmill, saved: SavedDevice(id: UUID(), name: nil), connected: false)
        == "Saved treadmill · Not connected")
    #expect(DeviceText.rowDetail(kind: .heartRateMonitor, saved: SavedDevice(id: UUID(), name: nil), connected: true)
        == "Saved heart rate monitor · Connected")
}

@Test func findSheetWording() {
    #expect(DeviceText.findTitle(.treadmill) == "Choose a treadmill")
    #expect(DeviceText.findTitle(.heartRateMonitor) == "Choose a heart rate monitor")
    #expect(DeviceText.findHint(.treadmill)
        == "Switch on your treadmill. If a phone app is connected to it, close that app first, or the treadmill won't show up.")
    #expect(DeviceText.findHint(.heartRateMonitor) == "Put on your heart rate monitor so it wakes up.")
    #expect(DeviceText.looking == "Looking for nearby devices…")
}

@Test func forgetWording() {
    #expect(DeviceText.forgetQuestion(.treadmill) == "Forget the treadmill?")
    #expect(DeviceText.forgetQuestion(.heartRateMonitor) == "Forget the heart rate monitor?")
    #expect(DeviceText.forgetExplanation
        == "Strider disconnects from it and stops connecting to it. You can choose it again with Find…")
}

@Test func devicesSectionButtonAndHeadingWording() {
    #expect(DeviceText.devicesHeading == "Devices")
    #expect(DeviceText.findButton == "Find…")
    #expect(DeviceText.forgetButton == "Forget")
    #expect(DeviceText.chooseButton == "Choose")
    #expect(DeviceText.cancelButton == "Cancel")
}

@Test func findRowWording() {
    #expect(DeviceText.inUse == "In use")
    #expect(DeviceText.chosenAsOther(lookingFor: .heartRateMonitor) == "Your treadmill")
    #expect(DeviceText.chosenAsOther(lookingFor: .treadmill) == "Your heart rate monitor")
    #expect(DeviceText.chosenAsOtherHelp(lookingFor: .heartRateMonitor)
        == "This is already your treadmill. One device can't be both your treadmill and your heart rate monitor.")
    #expect(DeviceText.chosenAsOtherHelp(lookingFor: .treadmill)
        == "This is already your heart rate monitor. One device can't be both your treadmill and your heart rate monitor.")
}

@Test func findRowsShowTheNameAndSignalWhenKnown() {
    let seen = FindRow(id: UUID(), name: "KS-AP-MC11", signal: .fair, status: .available)
    let notSeen = FindRow(id: UUID(), name: nil, signal: nil, status: .inUse)
    #expect(seen.displayName == "KS-AP-MC11")
    #expect(seen.detail == "Fair signal")
    #expect(notSeen.displayName == "Unnamed device")
    #expect(notSeen.detail == nil)
}
