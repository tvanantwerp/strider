import Foundation

/// Where a device stands in the list for choosing a device of one kind.
public enum FindRowStatus: Equatable, Sendable {
    /// Already chosen as the kind being looked for.
    case inUse
    /// Already chosen as the other kind. One device can't be both, because
    /// using it for both would break its connection.
    case chosenAsOtherKind
    /// Free to choose.
    case available
}

/// One row in the list for choosing a treadmill or a heart rate monitor.
public struct FindRow: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String?
    /// The latest signal, or nil when the device hasn't been seen in this search.
    public let signal: SignalStrength?
    public let status: FindRowStatus

    public init(id: UUID, name: String?, signal: SignalStrength?, status: FindRowStatus) {
        self.id = id
        self.name = name
        self.signal = signal
        self.status = status
    }

    /// Whether choosing this row would change anything.
    public var canBeChosen: Bool { status == .available }

    /// Where the device `id` stands, given the device chosen as the kind
    /// being looked for and the one chosen as the other kind.
    public static func status(of id: UUID, chosenID: UUID?, otherKindID: UUID?) -> FindRowStatus {
        if id == chosenID { return .inUse }
        if id == otherKindID { return .chosenAsOtherKind }
        return .available
    }
}

extension FoundDeviceList {
    /// The rows to show while looking for one kind of device.
    ///
    /// The device already chosen comes first, even when it isn't being seen:
    /// a connected treadmill usually stops announcing itself, and leaving it
    /// out would look as if it were lost. The rest keep the list's order.
    /// The device chosen as the other kind keeps its place, marked so it
    /// can't be chosen, and is left out when it isn't seen.
    ///
    /// - Parameters:
    ///   - chosenID: The device chosen as the kind being looked for.
    ///   - chosenName: The name it was saved with. A name seen now wins.
    ///   - otherKindID: The device chosen as the other kind.
    public func rows(chosenID: UUID?, chosenName: String?, otherKindID: UUID?) -> [FindRow] {
        var rows = devices.map { device in
            FindRow(
                id: device.id, name: device.name, signal: device.signal,
                status: FindRow.status(of: device.id, chosenID: chosenID, otherKindID: otherKindID))
        }
        guard let chosenID else { return rows }
        if let index = rows.firstIndex(where: { $0.id == chosenID }) {
            let seen = rows.remove(at: index)
            rows.insert(FindRow(id: chosenID, name: seen.name ?? chosenName, signal: seen.signal, status: .inUse), at: 0)
        } else {
            rows.insert(FindRow(id: chosenID, name: chosenName, signal: nil, status: .inUse), at: 0)
        }
        return rows
    }
}
