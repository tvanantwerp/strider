import Foundation

/// The plain text that Copy Device Info puts on the clipboard, for pasting into a bug report.
///
/// It holds the app and macOS versions, and for each chosen device its Bluetooth name, what it
/// offers and its last few messages as hex. Those messages include a few seconds of the
/// treadmill's readings and the heart rate. It never holds walk history, settings or the Mac's
/// Bluetooth IDs for the devices.
public enum DeviceReport {
    /// One chosen (or not chosen) device, as the report needs it.
    public struct Device: Equatable, Sendable {
        public var kind: DeviceKind
        /// The name saved when the device was chosen, used if the device hasn't given one this run.
        public var chosenName: String?
        public var isChosen: Bool
        public var isConnected: Bool
        /// What Strider learned about it since it opened, or nil if it hasn't connected yet.
        public var details: DeviceDetails?

        public init(kind: DeviceKind, chosenName: String?, isChosen: Bool, isConnected: Bool, details: DeviceDetails?) {
            self.kind = kind
            self.chosenName = chosenName
            self.isChosen = isChosen
            self.isConnected = isConnected
            self.details = details
        }
    }

    /// The whole report. Ends with a line break.
    ///
    /// - Parameters:
    ///   - appVersion: Strider's version, such as "Version 1.1 (build 12)".
    ///   - systemVersion: macOS's version, such as "Version 26.2 (Build 25C56)".
    ///   - isPretend: True in a simulated run, so a pasted report can't be mistaken for real devices.
    public static func text(appVersion: String, systemVersion: String, isPretend: Bool, devices: [Device]) -> String {
        var lines = ["Strider: \(appVersion)", "macOS: \(systemVersion)"]
        if isPretend { lines.append("These are pretend devices from a simulated run, not real ones.") }
        for device in devices {
            lines.append("")
            lines += deviceLines(device)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func deviceLines(_ device: Device) -> [String] {
        let title = switch device.kind {
        case .treadmill: "Treadmill"
        case .heartRateMonitor: "Heart rate monitor"
        }
        guard device.isChosen else { return ["\(title): none chosen"] }
        let name = device.details?.name ?? device.chosenName ?? "no name"
        guard let details = device.details else {
            return ["\(title): \(name), not connected", "  Nothing more is known until it connects."]
        }
        let state = if device.isConnected {
            "connected"
        } else if details.isBluetoothConnected {
            "connecting. Bluetooth is connected, but its readings aren't on yet."
        } else {
            "not connected. These details are from when it was last connected."
        }
        var lines = ["\(title): \(name), \(state)"]
        if device.kind == .treadmill {
            lines.append("  Speed range: " + speedRangeText(details))
            lines += featureLines(details)
        }
        lines += serviceLines(details)
        return lines
    }

    private static func speedRangeText(_ details: DeviceDetails) -> String {
        guard let bytes = details.latestReceived(from: "2AD4") else { return missingText(details, "2AD4") }
        guard let range = try? SpeedRange.parse(bytes) else { return "\(bytes.hex), too short to read" }
        return "\(kmh(range.minimum)) to \(kmh(range.maximum)) km/h, in steps of \(kmh(range.increment)) km/h (\(bytes.hex))"
    }

    private static func featureLines(_ details: DeviceDetails) -> [String] {
        guard let bytes = details.latestReceived(from: "2ACC") else { return ["  Features: " + missingText(details, "2ACC")] }
        guard let features = try? MachineFeatures.parse(bytes) else { return ["  Features: \(bytes.hex), too short to read"] }
        return [
            "  Features: \(bytes.hex)",
            "    Reports: " + list(features.readings),
            "    Accepts a target for: " + list(features.targets),
        ]
    }

    /// Why a value the treadmill should describe itself with isn't there.
    ///
    /// Only the Fitness Machine service's own characteristic counts, and "not offered" is said
    /// only once that service's characteristics are known, or the treadmill has no such service.
    private static func missingText(_ details: DeviceDetails, _ characteristic: String) -> String {
        if let problem = details.readProblems[characteristic] { return "could not be read: \(problem)" }
        guard !details.services.isEmpty else {
            return details.servicesProblem == nil ? "not read yet" : "unknown, because its services could not be listed"
        }
        guard let service = details.service(fitnessMachine) else { return "not offered" }
        guard let characteristics = service.characteristics else {
            return service.problem == nil
                ? "not read yet"
                : "unknown, because the Fitness Machine service's characteristics could not be listed"
        }
        guard let found = characteristics.first(where: { $0.uuid == characteristic }) else { return "not offered" }
        return found.properties.contains(.read) ? "not read yet" : "offered, but can't be read"
    }

    private static let fitnessMachine = "1826"

    private static func serviceLines(_ details: DeviceDetails) -> [String] {
        var lines: [String] = []
        var listed: Set<String> = []
        if details.services.isEmpty {
            if let problem = details.servicesProblem {
                lines.append("  Services could not be listed: \(problem)")
            } else {
                lines.append("  Services: none found yet")
            }
        } else {
            if let problem = details.servicesProblem {
                lines.append("  The last try to list services failed: \(problem)")
            }
            lines.append("  Services, with the last few messages from each, oldest first:")
            for service in details.services {
                lines.append("    " + labelled(service.uuid))
                guard let characteristics = service.characteristics else {
                    lines.append("      " + (service.problem.map { "could not list its characteristics: \($0)" }
                        ?? "still looking for its characteristics"))
                    continue
                }
                for characteristic in characteristics {
                    let properties = characteristic.properties.words
                    let suffix = properties.isEmpty ? "" : " (\(properties.joined(separator: ", ")))"
                    lines.append("      " + labelled(characteristic.uuid) + suffix)
                    lines += messageLines(details.messages[characteristic.uuid], indent: "        ")
                    listed.insert(characteristic.uuid)
                }
            }
        }
        let others = details.messages.keys.filter { !listed.contains($0) }.sorted()
        if !others.isEmpty {
            lines.append("  Other messages:")
            for uuid in others {
                lines.append("    " + labelled(uuid))
                lines += messageLines(details.messages[uuid], indent: "      ")
            }
        }
        return lines
    }

    private static func messageLines(_ recent: RecentMessages?, indent: String) -> [String] {
        (recent?.all ?? []).map { message in
            let label = switch message.direction {
            case .received: "received"
            case .sent: "sent    "
            }
            return indent + label + " " + message.bytes.hex
        }
    }

    /// The ID followed by its name in the Bluetooth standard, when it has one.
    private static func labelled(_ uuid: String) -> String {
        guard let name = standardNames[uuid] else { return uuid }
        return "\(uuid) \(name)"
    }

    private static func kmh(_ hundredths: Int) -> String {
        String(format: "%.2f", Double(hundredths) / 100)
    }

    private static func list(_ words: [String]) -> String {
        words.isEmpty ? "nothing" : words.joined(separator: ", ")
    }

    /// Names for the standard services and characteristics a treadmill or heart rate monitor is likely to offer.
    private static let standardNames: [String: String] = [
        "1800": "Generic Access",
        "1801": "Generic Attribute",
        "180A": "Device Information",
        "180D": "Heart Rate",
        "180F": "Battery",
        "1814": "Running Speed and Cadence",
        "1816": "Cycling Speed and Cadence",
        "1826": "Fitness Machine",
        "2A00": "Device Name",
        "2A01": "Appearance",
        "2A04": "Connection Parameters",
        "2A05": "Service Changed",
        "2A19": "Battery Level",
        "2A23": "System ID",
        "2A24": "Model Number",
        "2A25": "Serial Number",
        "2A26": "Firmware Revision",
        "2A27": "Hardware Revision",
        "2A28": "Software Revision",
        "2A29": "Manufacturer Name",
        "2A37": "Heart Rate Measurement",
        "2A38": "Body Sensor Location",
        "2A39": "Heart Rate Control Point",
        "2A53": "Running Speed and Cadence Measurement",
        "2A54": "Running Speed and Cadence Feature",
        "2A5D": "Sensor Location",
        "2AA6": "Central Address Resolution",
        "2ACC": "Fitness Machine Feature",
        "2ACD": "Treadmill Data",
        "2AD3": "Training Status",
        "2AD4": "Supported Speed Range",
        "2AD5": "Supported Inclination Range",
        "2AD6": "Supported Resistance Level Range",
        "2AD7": "Supported Heart Rate Range",
        "2AD8": "Supported Power Range",
        "2AD9": "Fitness Machine Control Point",
        "2ADA": "Fitness Machine Status",
    ]
}

extension Data {
    /// The bytes as lowercase hex with no spaces, such as "6400b0040a00".
    var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
