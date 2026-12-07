import Testing
import TreadmillCore
@testable import TreadmillController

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
