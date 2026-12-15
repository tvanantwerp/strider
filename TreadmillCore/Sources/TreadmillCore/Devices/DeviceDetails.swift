import Foundation

/// One message to or from a device, kept for the Copy Device Info report.
public struct LoggedMessage: Equatable, Sendable {
    public enum Direction: Sendable {
        /// The device sent it, or it was read from the device.
        case received
        /// Strider wrote it to the device.
        case sent
    }

    public var direction: Direction
    public var bytes: Data

    public init(_ direction: Direction, _ bytes: Data) {
        self.direction = direction
        self.bytes = bytes
    }
}

/// The last few messages, oldest first. Older ones are dropped once there are `capacity` of them.
public struct RecentMessages: Equatable, Sendable {
    public let capacity: Int
    public private(set) var all: [LoggedMessage] = []

    public init(capacity: Int) {
        self.capacity = capacity
    }

    public mutating func append(_ message: LoggedMessage) {
        all.append(message)
        if all.count > capacity { all.removeFirst(all.count - capacity) }
    }
}

/// What a characteristic allows, using the same bits as the Bluetooth standard (and CoreBluetooth).
public struct CharacteristicProperties: OptionSet, Equatable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let broadcast = Self(rawValue: 0x01)
    public static let read = Self(rawValue: 0x02)
    public static let writeWithoutReply = Self(rawValue: 0x04)
    public static let write = Self(rawValue: 0x08)
    public static let notify = Self(rawValue: 0x10)
    public static let indicate = Self(rawValue: 0x20)
    public static let signedWrite = Self(rawValue: 0x40)
    public static let extendedProperties = Self(rawValue: 0x80)

    /// The properties in words, in the order of their bits.
    public var words: [String] {
        let named: [(Self, String)] = [
            (.broadcast, "broadcast"),
            (.read, "read"),
            (.writeWithoutReply, "write without reply"),
            (.write, "write"),
            (.notify, "notify"),
            (.indicate, "indicate"),
            (.signedWrite, "signed write"),
            (.extendedProperties, "extended properties"),
        ]
        return named.filter { contains($0.0) }.map(\.1)
    }
}

/// What Strider has learned about one connected device: its Bluetooth name, the services and
/// characteristics it offers, and the last few messages to and from each characteristic.
///
/// Used only for the Copy Device Info report. IDs are stored in their short, capitalised form,
/// so "00002acd-0000-1000-8000-00805f9b34fb", "2acd" and "2ACD" are the same characteristic.
public struct DeviceDetails: Equatable, Sendable {
    public struct Characteristic: Equatable, Sendable {
        public var uuid: String
        public var properties: CharacteristicProperties

        public init(uuid: String, properties: CharacteristicProperties) {
            self.uuid = DeviceKind.shortForm(uuid)
            self.properties = properties
        }
    }

    public struct Service: Equatable, Sendable {
        public var uuid: String
        public var characteristics: [Characteristic]

        public init(uuid: String, characteristics: [Characteristic]) {
            self.uuid = DeviceKind.shortForm(uuid)
            self.characteristics = characteristics
        }
    }

    /// How many messages are kept for each characteristic.
    public static let messagesKept = 6

    /// The name the device gives over Bluetooth, or nil if it gives none.
    public var name: String?
    /// The device's services, in the order it listed them.
    public private(set) var services: [Service] = []
    /// The last few messages for each characteristic, by its ID.
    public private(set) var messages: [String: RecentMessages] = [:]

    public init(name: String? = nil) {
        self.name = name
    }

    /// Replaces the list of services, with no characteristics yet. Messages are kept.
    public mutating func setServices(_ uuids: [String]) {
        services = uuids.map { Service(uuid: $0, characteristics: []) }
    }

    /// Sets the characteristics of the service with ID `service`. Does nothing for a service not in the list.
    public mutating func setCharacteristics(_ characteristics: [Characteristic], ofService service: String) {
        let id = DeviceKind.shortForm(service)
        guard let index = services.firstIndex(where: { $0.uuid == id }) else { return }
        services[index].characteristics = characteristics
    }

    /// Whether any service offers the characteristic with ID `characteristic`.
    public func offers(_ characteristic: String) -> Bool {
        let id = DeviceKind.shortForm(characteristic)
        return services.contains { $0.characteristics.contains { $0.uuid == id } }
    }

    public mutating func noteReceived(_ bytes: Data, from characteristic: String) {
        note(LoggedMessage(.received, bytes), for: characteristic)
    }

    public mutating func noteSent(_ bytes: Data, to characteristic: String) {
        note(LoggedMessage(.sent, bytes), for: characteristic)
    }

    /// The newest message received from the characteristic with ID `characteristic`, or nil if none has arrived.
    public func latestReceived(from characteristic: String) -> Data? {
        messages[DeviceKind.shortForm(characteristic)]?.all.last { $0.direction == .received }?.bytes
    }

    private mutating func note(_ message: LoggedMessage, for characteristic: String) {
        messages[DeviceKind.shortForm(characteristic), default: RecentMessages(capacity: Self.messagesKept)].append(message)
    }
}
