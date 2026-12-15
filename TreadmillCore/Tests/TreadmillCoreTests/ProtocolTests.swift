import Foundation
import Testing
@testable import TreadmillCore

@Test func decodesTreadmillPacketFromSpec() throws {
    let r = try TreadmillDataParser.parse(Data(hex: "84249001a01e003402000000941bcd2d00"))
    #expect(r == TreadmillReading(speedHundredthsKmh: 400, distanceMeters: 7840, kilocalories: 564, elapsedSeconds: 7060, steps: 11725))
}
@Test func decodesEarlierPacket() throws {
    let r = try TreadmillDataParser.parse(Data(hex: "84249001821900d601000000f816262600"))
    #expect(r.distanceMeters == 6530 && r.elapsedSeconds == 5880 && r.steps == 9766)
}
@Test func shortPacketThrows() {
    #expect(throws: ProtocolError.self) { try TreadmillDataParser.parse(Data(hex: "842490")) }
}
@Test func decodesHeartRate8And16Bit() throws {
    #expect(try StrapParser.heartRate(Data(hex: "005c")) == 92)
    #expect(try StrapParser.heartRate(Data(hex: "015c00")) == 92)
}
@Test func decodesHeartRateSensorContact() throws {
    // Flags bit 2 says the strap reports skin contact; bit 1 says whether it has it.
    #expect(try StrapParser.heartRateMeasurement(Data(hex: "005c")) == HeartRateMeasurement(beatsPerMinute: 92, sensorContact: nil))
    #expect(try StrapParser.heartRateMeasurement(Data(hex: "025c")) == HeartRateMeasurement(beatsPerMinute: 92, sensorContact: nil))
    #expect(try StrapParser.heartRateMeasurement(Data(hex: "065c")) == HeartRateMeasurement(beatsPerMinute: 92, sensorContact: true))
    #expect(try StrapParser.heartRateMeasurement(Data(hex: "0400")) == HeartRateMeasurement(beatsPerMinute: 0, sensorContact: false))
    #expect(try StrapParser.heartRateMeasurement(Data(hex: "075c00")) == HeartRateMeasurement(beatsPerMinute: 92, sensorContact: true))
}
@Test func shortHeartRatePacketThrows() {
    #expect(throws: ProtocolError.self) { try StrapParser.heartRateMeasurement(Data(hex: "01")) }
}
@Test func decodesCadence() throws {
    let c = try StrapParser.cadence(Data(hex: "00210132"))
    #expect(c.cadencePerMinute == 50 && !c.isRunning)
    #expect(abs(c.speedMetersPerSecond - 289.0 / 256.0) < 0.0001)
}
@Test func decodesSpeedRange() throws {
    #expect(try SpeedRange.parse(Data(hex: "6400b0040a00")) == SpeedRange(minimum: 100, maximum: 1200, increment: 10))
}
@Test func encodesControlCommands() {
    #expect(ControlCommand.requestControl.bytes == Data(hex: "00"))
    #expect(ControlCommand.setSpeed(hundredthsKmh: 420).bytes == Data(hex: "02a401"))
    #expect(ControlCommand.setSpeed(hundredthsKmh: 400).bytes == Data(hex: "029001"))
    #expect(ControlCommand.startOrResume.bytes == Data(hex: "07"))
    #expect(ControlCommand.pause.bytes == Data(hex: "0802"))
}
@Test func decodesControlReplies() throws {
    #expect(try ControlReply.parse(Data(hex: "800001")) == ControlReply(requestOpcode: 0, result: .success))
    #expect(try ControlReply.parse(Data(hex: "800205")).result == .controlNotPermitted)
    #expect(try ControlReply.parse(Data(hex: "8002019001")).result == .success)
}
@Test func decodesMachineStatusTargetSpeed() throws {
    #expect(try MachineStatus.parse(Data(hex: "05e001")) == .targetSpeedChanged(hundredthsKmh: 480))
    #expect(try MachineStatus.parse(Data(hex: "059001")) == .targetSpeedChanged(hundredthsKmh: 400))
}
@Test func decodesStopPauseAndResetMachineStatus() throws {
    #expect(try MachineStatus.parse(Data(hex: "0201")) == .stoppedByUser)
    #expect(try MachineStatus.parse(Data(hex: "0202")) == .pausedByUser)
    #expect(try MachineStatus.parse(Data(hex: "01")) == .reset)
}
@Test func decodesSafetyKeyMachineStatus() throws {
    #expect(try MachineStatus.parse(Data(hex: "03")) == .stoppedBySafetyKey)
}
@Test func decodesStartedMachineStatus() throws {
    #expect(try MachineStatus.parse(Data(hex: "04")) == .started)
}
@Test func decodesOtherMachineStatus() throws {
    #expect(try MachineStatus.parse(Data(hex: "06")) == .other(opcode: 6))
    #expect(try MachineStatus.parse(Data(hex: "0203")) == .other(opcode: 2))
}
@Test func stopOrPauseWithoutItsReasonThrows() {
    #expect(throws: ProtocolError.self) { try MachineStatus.parse(Data(hex: "02")) }
}
@Test func shortTargetSpeedThrows() {
    #expect(throws: ProtocolError.self) { try MachineStatus.parse(Data(hex: "05e0")) }
}
