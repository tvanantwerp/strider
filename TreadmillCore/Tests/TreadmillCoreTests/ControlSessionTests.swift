import Testing
@testable import TreadmillCore

@Test func firstCommandAsksForControl() {
    var session = ControlSession()
    #expect(session.commands(for: .pause) == [.requestControl, .pause])
    #expect(session.commands(for: .pause) == [.pause])
}
@Test func connectionLostAsksAgain() {
    var session = ControlSession()
    _ = session.commands(for: .pause)
    session.connectionLost()
    #expect(session.commands(for: .startOrResume) == [.requestControl, .startOrResume])
}
@Test func requestingControlDirectlyMarksItRequested() {
    var session = ControlSession()
    #expect(session.commands(for: .requestControl) == [.requestControl])
    #expect(session.commands(for: .pause) == [.pause])
}
