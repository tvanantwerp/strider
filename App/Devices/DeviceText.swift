import Foundation

extension BluetoothAvailability {
    /// What to tell the owner when Bluetooth can't be used, or nil when it can (or hasn't said yet).
    var problem: String? {
        switch self {
        case .off: "Bluetooth is off. Turn it on to connect to the treadmill."
        case .notAllowed: "Strider isn't allowed to use Bluetooth. Allow it in System Settings, under Privacy & Security, Bluetooth."
        case .unsupported: "This Mac doesn't support Bluetooth Low Energy."
        case .on, .starting: nil
        }
    }
}

/// The wording for the devices the owner sees in the panel and in Settings.
enum DeviceText {
    /// The one thing to tell the owner about why the treadmill isn't connected, or nil when it is.
    /// A Bluetooth problem comes first, then no treadmill chosen, then a chosen treadmill that isn't connected.
    static func connectionNotice(bluetooth: BluetoothAvailability, treadmillChosen: Bool, treadmillConnected: Bool) -> String? {
        if let problem = bluetooth.problem { return problem }
        if !treadmillChosen { return "No treadmill chosen. Choose one in Settings." }
        if !treadmillConnected { return "Treadmill not connected. Make sure it's switched on and nearby." }
        return nil
    }
}
