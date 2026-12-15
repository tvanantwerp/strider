import Foundation
import Testing
import TreadmillCore
@testable import Strider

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

@Test @MainActor func simulatedTreadmillSaysWhenItPausesAndStarts() async throws {
    let h = Harness()
    h.advance(30)
    try await h.link.send(.pause)
    #expect(h.events.last == .treadmillPaused)
    h.advance(20)
    try await h.link.send(.startOrResume)
    h.advance(2)
    #expect(!h.events.contains(.treadmillStarted))
    h.advance(1)
    #expect(h.events.contains(.treadmillStarted))
}

@Test @MainActor func simulatedTreadmillRefusesToStartUntilTwoSecondsAfterTheBeltStops() async throws {
    let h = Harness()
    h.advance(30)
    try await h.link.send(.pause)
    h.advance(1)
    await #expect(throws: LinkError.rejected(.failed)) { try await h.link.send(.startOrResume) }
    while h.advance(1).last?.speedHundredthsKmh != 0 {}
    await #expect(throws: LinkError.rejected(.failed)) { try await h.link.send(.startOrResume) }
    h.advance(1)
    await #expect(throws: LinkError.rejected(.failed)) { try await h.link.send(.startOrResume) }
    h.advance(1)
    try await h.link.send(.startOrResume)
    h.advance(3)
    #expect(h.readings.last?.speedHundredthsKmh == 160)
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

/// Only the sightings among `events`.
private func seen(_ events: [LinkEvent]) -> [LinkEvent] {
    events.filter { if case .deviceSeen = $0 { true } else { false } }
}

/// The sightings the simulated link sends for `kind`, in list order.
@MainActor private func expectedSightings(_ kind: DeviceKind) -> [LinkEvent] {
    SimulatedLink.pretendDevices(kind).map { .deviceSeen(kind, id: $0.id, name: $0.name, rssi: $0.rssi) }
}

@Test @MainActor func simulatedFindingListsPretendDevicesOfThatKindOnly() {
    #expect(SimulatedLink.pretendDevices(.treadmill).map(\.name) == ["KS-AP-MC11", "Office Treadmill"])
    #expect(SimulatedLink.pretendDevices(.heartRateMonitor).map(\.name) == ["HRMPro+:123456", "Chest Strap", nil])
    let h = Harness()
    h.events = []
    h.link.startFinding(.treadmill)
    #expect(h.events == expectedSightings(.treadmill))
}

@Test @MainActor func simulatedFindingRepeatsEachSecondUntilStopped() {
    let h = Harness()
    h.link.startFinding(.heartRateMonitor)
    h.events = []
    h.link.advance()
    #expect(seen(h.events) == expectedSightings(.heartRateMonitor))
    h.link.stopFinding()
    h.events = []
    h.link.advance()
    #expect(seen(h.events).isEmpty)
}

@Test @MainActor func simulatedFindingNeverConnectsOrSendsAnything() async {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, treadmillID: nil, heartRateMonitorID: nil)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    link.startFinding(.treadmill)
    for _ in 0..<3 { link.advance() }
    #expect(events.allSatisfy { if case .deviceSeen = $0 { true } else { false } })
    await #expect(throws: LinkError.notConnected) { try await link.send(.startOrResume) }
}

@Test @MainActor func simulatedTreadmillConnectsOnceChosen() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, treadmillID: nil, heartRateMonitorID: nil)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.useDevice(.treadmill, id: SimulatedLink.pretendDevices(.treadmill)[1].id)
    #expect(events == [.treadmillConnected])
    link.advance()
    #expect(events.contains { if case .reading = $0 { true } else { false } })
}

@Test @MainActor func simulatedChoosingAnotherTreadmillReconnects() {
    let h = Harness()
    h.events = []
    h.link.useDevice(.treadmill, id: SimulatedLink.pretendDevices(.treadmill)[1].id)
    #expect(h.events == [.treadmillDisconnected, .treadmillConnected])
}

@Test @MainActor func simulatedForgettingTheTreadmillStopsItsReadings() async {
    let h = Harness()
    h.events = []
    h.link.forgetDevice(.treadmill)
    #expect(h.events == [.treadmillDisconnected])
    #expect(h.advance(3).isEmpty)
    await #expect(throws: LinkError.notConnected) { try await h.link.send(.pause) }
}

@Test @MainActor func simulatedMonitorNeedsChoosingAndWanting() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, heartRateMonitorID: nil)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    #expect(!events.contains(.strapConnected))
    link.useDevice(.heartRateMonitor, id: SimulatedLink.pretendDevices(.heartRateMonitor)[0].id)
    #expect(events.last == .strapConnected)
    link.forgetDevice(.heartRateMonitor)
    #expect(events.last == .strapDisconnected)
}

@Test @MainActor func simulatedStopSlowsTheBeltAndStaysConnectedSendingReadings() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, stopAfterSeconds: 3)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    for _ in 0..<3 { link.advance() }
    #expect(!events.contains(.treadmillStopped))
    link.advance()
    #expect(events.contains(.treadmillStopped))
    for _ in 0..<60 { link.advance() }
    let readings = events.compactMap { if case .reading(let r) = $0 { r } else { nil } }
    let last = readings.last
    #expect(last?.speedHundredthsKmh == 0)
    #expect(last?.elapsedSeconds == 3)
    #expect(readings.suffix(50).allSatisfy { $0 == last })
    #expect(!events.contains(.treadmillDisconnected))
}

@Test @MainActor func simulatedStartAfterAStopBeginsAFreshSession() async throws {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, stopAfterSeconds: 30)
    var readings: [TreadmillReading] = []
    link.onEvent = { if case .reading(let r) = $0 { readings.append(r) } }
    link.start()
    for _ in 0..<45 { link.advance() }
    #expect(readings.last?.speedHundredthsKmh == 0)
    try await link.send(.startOrResume)
    for _ in 0..<3 { link.advance() }
    #expect(readings.last?.speedHundredthsKmh == 160)
    #expect(readings.last?.elapsedSeconds == 1)
    #expect(readings.last?.distanceMeters == 0)
}

@Test @MainActor func simulatedStopAndNoTreadmillStepsWorkTogether() async throws {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, stopAfterSeconds: 30, treadmillSendsSteps: false)
    var readings: [TreadmillReading] = []
    var stops = 0
    link.onEvent = {
        if case .reading(let r) = $0 { readings.append(r) }
        if case .treadmillStopped = $0 { stops += 1 }
    }
    link.start()
    for _ in 0..<45 { link.advance() }
    try await link.send(.startOrResume)
    for _ in 0..<3 { link.advance() }
    #expect(stops == 1)
    #expect(readings.last?.speedHundredthsKmh == 160)
    #expect(!readings.isEmpty && readings.allSatisfy { $0.steps == nil })
}

@Test @MainActor func simulatedFindingSwitchesToTheOtherKind() {
    let h = Harness()
    h.link.startFinding(.treadmill)
    h.events = []
    h.link.startFinding(.heartRateMonitor)
    #expect(h.events == expectedSightings(.heartRateMonitor))
    h.events = []
    h.link.advance()
    #expect(seen(h.events) == expectedSightings(.heartRateMonitor))
}

@Test @MainActor func simulatedChoosingAndFindingDoNothingOnceSwitchedOff() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, offAfterSeconds: 1, treadmillID: nil, heartRateMonitorID: nil)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    link.advance()
    link.advance()
    events = []
    link.useDevice(.treadmill, id: SimulatedLink.pretendDevices(.treadmill)[0].id)
    link.useDevice(.heartRateMonitor, id: SimulatedLink.pretendDevices(.heartRateMonitor)[0].id)
    link.startFinding(.treadmill)
    link.advance()
    #expect(events.isEmpty)
}

// MARK: Pretend devices without step counts

@Test @MainActor func simulatedTreadmillCanSendNoStepCounts() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, treadmillSendsSteps: false)
    var readings: [TreadmillReading] = []
    link.onEvent = { if case .reading(let r) = $0 { readings.append(r) } }
    link.start()
    for _ in 0..<10 { link.advance() }
    #expect(readings.count == 10)
    #expect(readings.allSatisfy { $0.steps == nil })
}

@Test @MainActor func simulatedStrapCanSendHeartRateOnly() {
    let link = SimulatedLink(tickInterval: nil, commandDelay: .zero, strapSendsSteps: false)
    var events: [LinkEvent] = []
    link.onEvent = { events.append($0) }
    link.start()
    link.setStrapWanted(true)
    for _ in 0..<10 { link.advance() }
    #expect(events.filter { if case .heartRate = $0 { true } else { false } }.count == 10)
    #expect(!events.contains { if case .cadence = $0 { true } else { false } })
}

@Test @MainActor func simulatedStepCountsAreOnUnlessTurnedOff() {
    let defaults = UserDefaults(suiteName: "SimulatedLinkTests-\(UUID().uuidString)")!
    #expect(SimulatedLink.requestedTreadmillSteps(defaults))
    #expect(SimulatedLink.requestedStrapSteps(defaults))
    // Launch arguments arrive as text, such as `-simulateTreadmillSteps NO`.
    defaults.set("NO", forKey: "simulateTreadmillSteps")
    defaults.set("NO", forKey: "simulateStrapSteps")
    #expect(!SimulatedLink.requestedTreadmillSteps(defaults))
    #expect(!SimulatedLink.requestedStrapSteps(defaults))
    defaults.set("YES", forKey: "simulateTreadmillSteps")
    #expect(SimulatedLink.requestedTreadmillSteps(defaults))
}
