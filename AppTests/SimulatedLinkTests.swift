import Testing
import TreadmillCore
@testable import TreadmillController

/// A simulated link that only moves when the test calls `advance()`, with every event it sends.
@MainActor private final class Harness {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero)
    var events: [LinkEvent] = []

    /// Starts the link and asks for the strap, as the app does once a walk is under way.
    init() {
        link.onEvent = { [unowned self] in events.append($0) }
        link.start()
        link.setStrapWanted(true)
    }

    var readings: [TreadmillReading] {
        events.compactMap { if case .reading(let r) = $0 { r } else { nil } }
    }

    /// Advances `seconds` ticks and returns only the readings sent during them.
    @discardableResult
    func advance(_ seconds: Int) -> [TreadmillReading] {
        let before = readings.count
        for _ in 0..<seconds { link.advance() }
        return Array(readings.dropFirst(before))
    }
}

@Test @MainActor func simulatedLinkConnectsAndStartsWalkingAt400() {
    let h = Harness()
    #expect(h.events == [.treadmillConnected, .strapConnected])
    let first = h.advance(1)
    #expect(first.map(\.speedHundredthsKmh) == [400])
    #expect(first.first?.elapsedSeconds == 1)
}

@Test @MainActor func simulatedLinkCountersMoveRealistically() {
    let h = Harness()
    let last = h.advance(60).last!
    #expect(last.elapsedSeconds == 60)
    #expect(last.distanceMeters == 60)  // 66.7 m walked, shown in 10 m jumps
    #expect((95...105).contains(last.steps ?? 0))
    #expect(h.readings.allSatisfy { $0.distanceMeters % 10 == 0 })
    let heartRates = h.events.compactMap { if case .heartRate(let bpm) = $0 { bpm } else { nil } }
    #expect(heartRates.count == 60 && heartRates.allSatisfy { (90...110).contains($0) })
    #expect(h.events.contains(.cadence(49)))
}

@Test @MainActor func simulatedLinkRampsTowardNewTarget() async throws {
    let h = Harness()
    try await h.link.send(.setSpeed(hundredthsKmh: 480))
    #expect(h.events.last == .targetSpeed(480))
    #expect(h.advance(4).map(\.speedHundredthsKmh) == [430, 460, 480, 480])
}

@Test @MainActor func simulatedPauseStopsReadingsThreeSecondsAfterBeltStops() async throws {
    let h = Harness()
    h.advance(30)
    let beforePause = h.readings.last!
    try await h.link.send(.pause)
    let slowing = h.advance(20)
    let stopIndex = slowing.firstIndex { $0.speedHundredthsKmh == 0 }!
    #expect(slowing.count == stopIndex + 1 + 3)
    #expect(slowing.allSatisfy { $0.elapsedSeconds == beforePause.elapsedSeconds })
    #expect(h.events.suffix(3).allSatisfy { if case .reading = $0 { false } else { true } })
}

@Test @MainActor func simulatedResumeRestartsAt160AfterCountdown() async throws {
    let h = Harness()
    h.advance(30)
    try await h.link.send(.pause)
    h.advance(20)
    let paused = h.readings.last!
    try await h.link.send(.startOrResume)
    #expect(h.advance(2).isEmpty)
    let resumed = h.advance(1)
    #expect(resumed.map(\.speedHundredthsKmh) == [160])
    #expect(resumed.first!.elapsedSeconds == paused.elapsedSeconds + 1)
    #expect(resumed.first!.distanceMeters >= paused.distanceMeters)
    #expect((resumed.first!.steps ?? 0) >= (paused.steps ?? 0))
}

@Test @MainActor func simulatedLinkRefusesInvalidSpeedWithoutActingOnIt() async {
    let h = Harness()
    for speed in [90, 405, 1210] {
        await #expect(throws: LinkError.invalidSpeed) { try await h.link.send(.setSpeed(hundredthsKmh: speed)) }
    }
    #expect(h.events == [.treadmillConnected, .strapConnected])
    #expect(h.advance(3).map(\.speedHundredthsKmh) == [400, 400, 400])
}

@Test @MainActor func simulatedTreadmillTurnsOffAfterTheGivenSeconds() async {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, offAfterSeconds: 3)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    for _ in 0..<3 { link.advance() }
    #expect(events.filter { if case .reading = $0 { true } else { false } }.count == 3)
    events = []
    for _ in 0..<10 { link.advance() }
    #expect(events == [.treadmillDisconnected, .strapDisconnected])
    await #expect(throws: LinkError.notConnected) { try await link.send(.startOrResume) }
}

@Test @MainActor func simulatedStrapConnectsOnlyWhileWanted() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.advance()
    #expect(events.contains(.treadmillConnected))
    #expect(!events.contains(.strapConnected))
    #expect(!events.contains { if case .heartRate = $0 { true } else { false } })

    events = []
    link.setStrapWanted(true)
    link.setStrapWanted(true)
    link.advance()
    #expect(events.first == .strapConnected)
    #expect(events.filter { $0 == .strapConnected }.count == 1)
    #expect(events.contains { if case .heartRate = $0 { true } else { false } })

    events = []
    link.setStrapWanted(false)
    link.advance()
    #expect(events.first == .strapDisconnected)
    #expect(!events.contains { if case .heartRate = $0 { true } else { false } })
}

@Test @MainActor func simulatedStrapReportsNoSkinContactAfterTheGivenSeconds() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, strapOffAfterSeconds: 2)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    link.advance()
    link.advance()
    #expect(events.contains(.sensorContact(true)))
    #expect(!events.contains(.sensorContact(false)))
    events = []
    link.advance()
    #expect(events.contains(.sensorContact(false)))
    #expect(!events.contains { if case .heartRate = $0 { true } else { false } })
}

@Test @MainActor func simulatedTreadmillTurningOffDoesNotReportAStrapThatWasNotConnected() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, offAfterSeconds: 1)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.advance()
    events = []
    link.advance()
    #expect(events == [.treadmillDisconnected])
}
