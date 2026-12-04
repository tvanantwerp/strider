import Foundation

/// A command we can write to the Fitness Machine Control Point (0x2AD9).
public enum ControlCommand: Equatable, Sendable {
    case requestControl
    case setSpeed(hundredthsKmh: Int)
    case startOrResume
    case pause

    /// The bytes to write to the treadmill.
    public var bytes: Data {
        switch self {
        case .requestControl:
            return Data([0x00])
        case .setSpeed(let speed):
            return Data([0x02, UInt8(truncatingIfNeeded: speed), UInt8(truncatingIfNeeded: speed >> 8)])
        case .startOrResume:
            return Data([0x07])
        case .pause:
            return Data([0x08, 0x02])
        }
    }
}

/// The outcome the treadmill reports for a command.
public enum ControlResult: UInt8, Sendable {
    case success = 1
    case notSupported = 2
    case invalidParameter = 3
    case failed = 4
    case controlNotPermitted = 5
}

/// The treadmill's answer to a command: `80 <command> <result>`, optionally followed by extra bytes.
public struct ControlReply: Equatable, Sendable {
    public var requestOpcode: UInt8
    public var result: ControlResult

    public init(requestOpcode: UInt8, result: ControlResult) {
        self.requestOpcode = requestOpcode
        self.result = result
    }

    /// Decodes a reply. Extra bytes after the result are ignored. An unknown result code counts as `failed`.
    public static func parse(_ data: Data) throws(ProtocolError) -> ControlReply {
        var reader = ByteReader(data)
        try reader.skip(1)
        let opcode = try reader.readLittleEndian(1)
        let code = try reader.readLittleEndian(1)
        return ControlReply(
            requestOpcode: UInt8(opcode),
            result: ControlResult(rawValue: UInt8(code)) ?? .failed
        )
    }
}
