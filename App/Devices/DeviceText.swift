import Foundation
import TreadmillCore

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

    /// The heading of the Devices section in Settings.
    static let devicesHeading = "Devices"
    static let findButton = "Find…"
    static let forgetButton = "Forget"
    static let chooseButton = "Choose"
    static let cancelButton = "Cancel"

    /// The line under a device's name in Settings: what is chosen and whether it is connected,
    /// or what to do when nothing is chosen yet.
    static func rowDetail(kind: DeviceKind, saved: SavedDevice?, connected: Bool) -> String {
        guard let saved else {
            switch kind {
            case .treadmill: return "No treadmill chosen. Switch it on and click Find…"
            case .heartRateMonitor: return "No heart rate monitor chosen. Put it on and click Find…"
            }
        }
        let name = saved.name ?? "Saved \(kind.title.lowercased())"
        let state: String
        if connected {
            state = "Connected"
        } else {
            state = kind == .treadmill ? "Not connected" : "Connects during a walk"
        }
        return "\(name) · \(state)"
    }

    static func findTitle(_ kind: DeviceKind) -> String {
        switch kind {
        case .treadmill: "Choose a treadmill"
        case .heartRateMonitor: "Choose a heart rate monitor"
        }
    }

    static func findHint(_ kind: DeviceKind) -> String {
        switch kind {
        case .treadmill: "Switch on your treadmill. If a phone app is connected to it, close that app first, or the treadmill won't show up."
        case .heartRateMonitor: "Put on your heart rate monitor so it wakes up."
        }
    }

    static let looking = "Looking for nearby devices…"

    static func forgetQuestion(_ kind: DeviceKind) -> String {
        switch kind {
        case .treadmill: "Forget the treadmill?"
        case .heartRateMonitor: "Forget the heart rate monitor?"
        }
    }

    static let forgetExplanation = "Strider disconnects from it and stops connecting to it. You can choose it again with Find…"

    /// The label of the Copy Device Info row in Settings.
    static let copyInfoTitle = "Device info"
    static let copyInfoButton = "Copy Device Info"

    /// The line under the Copy Device Info row: what it copies, or that it was copied.
    static func copyInfoDetail(copied: Bool) -> String {
        copied
            ? "Copied. Paste it into your bug report."
            : "Copies device names, what your devices support and their last few messages, including a few seconds of "
                + "readings and heart rate. Not your walk history or settings."
    }

    /// The mark beside the device already chosen, in the Find list.
    static let inUse = "In use"

    /// The label beside a device already chosen as the other kind, in the list for choosing `kind`.
    static func chosenAsOther(lookingFor kind: DeviceKind) -> String {
        "Your \(kind.other.title.lowercased())"
    }

    /// The tooltip on a device already chosen as the other kind, saying why it can't be chosen and what to do.
    static func chosenAsOtherHelp(lookingFor kind: DeviceKind) -> String {
        let other = kind.other.title.lowercased()
        return "This is already your \(other), and one device can't be both. To use it here, first Forget it as your \(other)."
    }
}

extension DeviceKind {
    /// The name shown for this kind of device.
    var title: String {
        switch self {
        case .treadmill: "Treadmill"
        case .heartRateMonitor: "Heart rate monitor"
        }
    }
}

extension SignalStrength {
    /// How strong a found device's signal is, in words, shown next to it while finding.
    var label: String {
        switch self {
        case .strong: "Strong signal"
        case .fair: "Fair signal"
        case .weak: "Weak signal"
        case .unknown: "Signal unknown"
        }
    }
}

extension FindRow {
    /// The device's name, or a stand-in when it doesn't announce one.
    var displayName: String { name ?? "Unnamed device" }

    /// The line under the name: the signal, or nothing when the device hasn't been seen in this search.
    var detail: String? { signal?.label }
}
