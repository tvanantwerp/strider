import Foundation

/// The speeds the treadmill accepts, all in hundredths of a km/h.
public struct SpeedRange: Equatable, Sendable {
    public var minimum: Int
    public var maximum: Int
    public var increment: Int

    public init(minimum: Int, maximum: Int, increment: Int) {
        self.minimum = minimum
        self.maximum = maximum
        self.increment = increment
    }

    /// True when `hundredthsKmh` is within the range and a whole number of increments above the minimum.
    public func accepts(_ hundredthsKmh: Int) -> Bool {
        (minimum...maximum).contains(hundredthsKmh) && (hundredthsKmh - minimum) % increment == 0
    }

    /// Decodes the Supported Speed Range characteristic (0x2AD4): minimum, maximum, increment, 2 bytes each.
    public static func parse(_ data: Data) throws(ProtocolError) -> SpeedRange {
        var reader = ByteReader(data)
        return SpeedRange(
            minimum: try reader.readLittleEndian(2),
            maximum: try reader.readLittleEndian(2),
            increment: try reader.readLittleEndian(2)
        )
    }
}
