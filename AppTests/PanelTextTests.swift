import Testing
import SwiftUI
@testable import Strider

@Test func primaryButtonReadsStartPauseOrResume() {
    #expect(BeltState.idle.primaryActionTitle == "Start")
    #expect(BeltState.moving.primaryActionTitle == "Pause")
    #expect(BeltState.paused.primaryActionTitle == "Resume")
    #expect(BeltState.waitingToResume.primaryActionTitle == "Cancel Resume")
}

@Test func primaryButtonIsRedOnlyWhileTheBeltMoves() {
    #expect(BeltState.idle.primaryActionColor == BeltState.goGreen)
    #expect(BeltState.moving.primaryActionColor == .red)
    #expect(BeltState.paused.primaryActionColor == BeltState.goGreen)
    #expect(BeltState.waitingToResume.primaryActionColor == .gray)
}

@Test func footerNamesTheHeartRateDeviceByWhatItDoes() {
    #expect(PanelView.heartRateLabel == "Heart rate")
}
