import Testing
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
