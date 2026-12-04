import Foundation

/// A message from the Fitness Machine Status characteristic (0x2ADA).
///
/// The treadmill announces a new target speed here as soon as it is set, from the Mac or the panel,
/// while the belt itself takes several seconds to reach it.
public enum MachineStatus: Equatable, Sendable {
    /// `05` followed by the new target speed, 2 bytes little-endian, in 0.01 km/h.
    case targetSpeedChanged(hundredthsKmh: Int)
    /// Any other status, such as `02 02` ("paused by user") or `04` ("started").
    case other(opcode: UInt8)

    /// Decodes a status packet. Only the target-speed message is read in full.
    public static func parse(_ data: Data) throws(ProtocolError) -> MachineStatus {
        var reader = ByteReader(data)
        let opcode = UInt8(try reader.readLittleEndian(1))
        guard opcode == 0x05 else { return .other(opcode: opcode) }
        return .targetSpeedChanged(hundredthsKmh: try reader.readLittleEndian(2))
    }
}
