import Testing
import TreadmillCore
@testable import TreadmillController

@Test @MainActor func fakeLinkRecordsCommands() async throws {
    let fake = FakeLink()
    try await fake.send(.pause)
    #expect(fake.sent == [.pause])
}

@Test @MainActor func fakeLinkRecordsThenRejects() async {
    let fake = FakeLink()
    fake.nextResult = .controlNotPermitted
    await #expect(throws: LinkError.rejected(.controlNotPermitted)) { try await fake.send(.startOrResume) }
    #expect(fake.sent == [.startOrResume])
}
