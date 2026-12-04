import Foundation

/// A reading from the strap's Running Speed and Cadence service.
public struct RunningCadence: Equatable, Sendable {
    public var speedMetersPerSecond: Double
    public var cadencePerMinute: Int
    public var isRunning: Bool

    public init(speedMetersPerSecond: Double, cadencePerMinute: Int, isRunning: Bool) {
        self.speedMetersPerSecond = speedMetersPerSecond
        self.cadencePerMinute = cadencePerMinute
        self.isRunning = isRunning
    }
}

/// Decodes packets from the heart-rate strap.
public enum StrapParser {
    /// Heart Rate Measurement (0x2A37). Flag bit 0 says whether the value is 8 or 16 bits.
    public static func heartRate(_ data: Data) throws(ProtocolError) -> Int {
        var reader = ByteReader(data)
        let flags = try reader.readLittleEndian(1)
        return try reader.readLittleEndian(flags & 1 == 0 ? 1 : 2)
    }

    /// Running Speed and Cadence (0x2A53). Speed is in 1/256 metres per second.
    public static func cadence(_ data: Data) throws(ProtocolError) -> RunningCadence {
        var reader = ByteReader(data)
        let flags = try reader.readLittleEndian(1)
        let speed = try reader.readLittleEndian(2)
        let cadence = try reader.readLittleEndian(1)
        return RunningCadence(
            speedMetersPerSecond: Double(speed) / 256.0,
            cadencePerMinute: cadence,
            isRunning: flags & (1 << 2) != 0
        )
    }
}
