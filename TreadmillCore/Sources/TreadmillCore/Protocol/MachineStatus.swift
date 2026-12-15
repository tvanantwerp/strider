import Foundation

/// A message from the Fitness Machine Status characteristic (0x2ADA).
///
/// The treadmill announces a new target speed here as soon as it is set, from the Mac or the panel,
/// while the belt itself takes several seconds to reach it.
public enum MachineStatus: Equatable, Sendable {
    /// `01`: the treadmill was reset.
    case reset
    /// `02 01`: the belt was stopped by the user. The MC11 has no stop button, so it never sends this itself.
    case stoppedByUser
    /// `02 02`: the belt was paused by the user, from the Mac or the panel.
    case pausedByUser
    /// `03`: the belt was stopped by the safety key. Not yet seen from the MC11.
    case stoppedBySafetyKey
    /// `04`: the belt started, from the Mac or the panel. The MC11 sends it at the end of its 3, 2, 1 countdown.
    case started
    /// `05` followed by the new target speed, 2 bytes little-endian, in 0.01 km/h.
    case targetSpeedChanged(hundredthsKmh: Int)
    /// Any other status.
    case other(opcode: UInt8)

    /// Decodes a status packet.
    public static func parse(_ data: Data) throws(ProtocolError) -> MachineStatus {
        var reader = ByteReader(data)
        let opcode = UInt8(try reader.readLittleEndian(1))
        switch opcode {
        case 0x01:
            return .reset
        case 0x02:
            switch try reader.readLittleEndian(1) {
            case 0x01: return .stoppedByUser
            case 0x02: return .pausedByUser
            default: return .other(opcode: opcode)
            }
        case 0x03:
            return .stoppedBySafetyKey
        case 0x04:
            return .started
        case 0x05:
            return .targetSpeedChanged(hundredthsKmh: try reader.readLittleEndian(2))
        default:
            return .other(opcode: opcode)
        }
    }
}
