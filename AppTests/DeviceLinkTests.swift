import Testing
import TreadmillCore
@testable import Strider

@Test func speedCheckAllowsTreadmillSpeedsAndOtherCommands() throws {
    for command: ControlCommand in [.setSpeed(hundredthsKmh: 100), .setSpeed(hundredthsKmh: 1200),
                                    .requestControl, .pause, .startOrResume] {
        try command.checkSpeed()
    }
}

@Test(arguments: [0, 90, 405, 1210, 65_636])
func speedCheckRefusesSpeedsTheTreadmillMustNeverGet(speed: Int) {
    #expect(throws: LinkError.invalidSpeed) { try ControlCommand.setSpeed(hundredthsKmh: speed).checkSpeed() }
}

@Test func machineStatusBecomesALinkEventOnlyWhenTheAppUsesIt() {
    #expect(LinkEvent(.targetSpeedChanged(hundredthsKmh: 480)) == .targetSpeed(480))
    #expect(LinkEvent(.stoppedByUser) == .treadmillStopped)
    #expect(LinkEvent(.reset) == .treadmillStopped)
    #expect(LinkEvent(.stoppedBySafetyKey) == .treadmillStoppedBySafetyKey)
    #expect(LinkEvent(.pausedByUser) == .treadmillPaused)
    #expect(LinkEvent(.started) == .treadmillStarted)
    #expect(LinkEvent(.other(opcode: 6)) == nil)
}
