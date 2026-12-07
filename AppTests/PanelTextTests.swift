import Testing
@testable import TreadmillController

@Test func primaryButtonReadsStartPauseOrResume() {
    #expect(BeltState.idle.primaryActionTitle == "Start")
    #expect(BeltState.moving.primaryActionTitle == "Pause")
    #expect(BeltState.paused.primaryActionTitle == "Resume")
}
