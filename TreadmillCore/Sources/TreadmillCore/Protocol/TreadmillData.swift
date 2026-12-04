import Foundation

/// Something went wrong while reading bytes from the treadmill or strap.
public enum ProtocolError: Error, Equatable {
    /// The packet ended before a field we needed.
    case tooShort(needed: Int, got: Int)
}

/// One snapshot of the treadmill's own counters for the current session.
public struct TreadmillReading: Equatable, Sendable, Codable {
    public var speedHundredthsKmh: Int
    public var distanceMeters: Int
    public var kilocalories: Int
    public var elapsedSeconds: Int
    /// Nil when the treadmill did not include a step count in the packet.
    public var steps: Int?

    public init(speedHundredthsKmh: Int, distanceMeters: Int, kilocalories: Int, elapsedSeconds: Int, steps: Int?) {
        self.speedHundredthsKmh = speedHundredthsKmh
        self.distanceMeters = distanceMeters
        self.kilocalories = kilocalories
        self.elapsedSeconds = elapsedSeconds
        self.steps = steps
    }
}

/// Reads bytes one field at a time, throwing instead of crashing when they run out.
struct ByteReader {
    private let bytes: [UInt8]
    private var position = 0

    init(_ data: Data) { bytes = Array(data) }

    /// Reads `count` bytes as a little-endian number.
    mutating func readLittleEndian(_ count: Int) throws(ProtocolError) -> Int {
        guard position + count <= bytes.count else {
            throw .tooShort(needed: position + count, got: bytes.count)
        }
        var value = 0
        for offset in 0..<count {
            value |= Int(bytes[position + offset]) << (8 * offset)
        }
        position += count
        return value
    }

    /// Skips `count` bytes we don't use.
    mutating func skip(_ count: Int) throws(ProtocolError) {
        _ = try readLittleEndian(count)
    }
}

/// Decodes the Fitness Machine "Treadmill Data" packet (0x2ACD).
public enum TreadmillDataParser {
    /// Walks every optional field in the standard order, using the flags to know which are present.
    public static func parse(_ data: Data) throws(ProtocolError) -> TreadmillReading {
        var reader = ByteReader(data)
        let flags = try reader.readLittleEndian(2)
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }

        var speed = 0
        var distance = 0
        var kilocalories = 0
        var elapsed = 0
        var steps: Int?

        // Bit 0 is backwards: when it is clear, speed is present.
        if !has(0) { speed = try reader.readLittleEndian(2) }
        if has(1) { try reader.skip(2) }                       // average speed
        if has(2) { distance = try reader.readLittleEndian(3) }
        if has(3) { try reader.skip(4) }                       // inclination and ramp angle
        if has(4) { try reader.skip(4) }                       // elevation gain
        if has(5) { try reader.skip(1) }                       // instantaneous pace
        if has(6) { try reader.skip(1) }                       // average pace
        if has(7) {
            kilocalories = try reader.readLittleEndian(2)
            try reader.skip(3)                                 // per hour (2) and per minute (1)
        }
        if has(8) { try reader.skip(1) }                       // heart rate
        if has(9) { try reader.skip(1) }                       // metabolic equivalent
        if has(10) { elapsed = try reader.readLittleEndian(2) }
        if has(11) { try reader.skip(2) }                      // remaining time
        if has(12) { try reader.skip(4) }                      // force on belt and power output
        if has(13) { steps = try reader.readLittleEndian(3) }  // KingSmith's own addition

        return TreadmillReading(
            speedHundredthsKmh: speed,
            distanceMeters: distance,
            kilocalories: kilocalories,
            elapsedSeconds: elapsed,
            steps: steps
        )
    }
}
