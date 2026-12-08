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

/// One reading from the strap's Heart Rate Measurement characteristic.
public struct HeartRateMeasurement: Equatable, Sendable {
    public var beatsPerMinute: Int
    /// Whether the strap is touching skin, or nil when the strap doesn't say.
    public var sensorContact: Bool?

    public init(beatsPerMinute: Int, sensorContact: Bool?) {
        self.beatsPerMinute = beatsPerMinute
        self.sensorContact = sensorContact
    }
}

/// Decodes packets from the heart-rate strap.
public enum StrapParser {
    /// Heart Rate Measurement (0x2A37), keeping only the heart rate.
    public static func heartRate(_ data: Data) throws(ProtocolError) -> Int {
        try heartRateMeasurement(data).beatsPerMinute
    }

    /// Heart Rate Measurement (0x2A37) with its skin contact report.
    ///
    /// Flag bit 0 says whether the value is 8 or 16 bits. Bit 2 says whether the strap reports
    /// skin contact at all, and if it does, bit 1 says whether it has contact.
    public static func heartRateMeasurement(_ data: Data) throws(ProtocolError) -> HeartRateMeasurement {
        var reader = ByteReader(data)
        let flags = try reader.readLittleEndian(1)
        let bpm = try reader.readLittleEndian(flags & 1 == 0 ? 1 : 2)
        let reportsContact = flags & (1 << 2) != 0
        return HeartRateMeasurement(
            beatsPerMinute: bpm,
            sensorContact: reportsContact ? flags & (1 << 1) != 0 : nil
        )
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
