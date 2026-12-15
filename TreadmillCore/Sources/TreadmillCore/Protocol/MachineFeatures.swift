import Foundation

/// What the treadmill says it can do, from the Fitness Machine Feature characteristic (0x2ACC).
///
/// The first 4 bytes say which readings it can report, the next 4 which targets it accepts.
/// Each is a set of bits, little-endian. Start and pause aren't feature bits in the standard.
public struct MachineFeatures: Equatable, Sendable {
    /// The bits for the readings it can report.
    public var readingBits: UInt32
    /// The bits for the targets it accepts.
    public var targetBits: UInt32

    public init(readingBits: UInt32, targetBits: UInt32) {
        self.readingBits = readingBits
        self.targetBits = targetBits
    }

    /// Decodes the 8 bytes of Fitness Machine Feature. Any bytes after them are ignored.
    public static func parse(_ data: Data) throws(ProtocolError) -> MachineFeatures {
        var reader = ByteReader(data)
        return MachineFeatures(
            readingBits: UInt32(try reader.readLittleEndian(4)),
            targetBits: UInt32(try reader.readLittleEndian(4))
        )
    }

    /// The readings it can report, in words, in the order of their bits. Bits the standard doesn't name are left out.
    public var readings: [String] { Self.words(for: readingBits, from: Self.readingNames) }

    /// The targets it accepts, in words, in the order of their bits. Bits the standard doesn't name are left out.
    public var targets: [String] { Self.words(for: targetBits, from: Self.targetNames) }

    private static let readingNames = [
        "average speed", "cadence", "total distance", "incline", "elevation gain", "pace",
        "step count", "resistance level", "stride count", "calories", "heart rate", "METs",
        "elapsed time", "remaining time", "power", "force on belt and power output", "remembers user data",
    ]

    private static let targetNames = [
        "speed", "incline", "resistance", "power", "heart rate", "calories", "steps", "strides",
        "distance", "training time", "time in 2 heart rate zones", "time in 3 heart rate zones",
        "time in 5 heart rate zones", "bike simulation", "wheel size", "spin down", "cadence",
    ]

    private static func words(for bits: UInt32, from names: [String]) -> [String] {
        names.indices.filter { bits & (1 << $0) != 0 }.map { names[$0] }
    }
}
