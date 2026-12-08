import Foundation
import SwiftData
import Testing
import TreadmillCore
@testable import TreadmillController

private let t0 = Date(timeIntervalSince1970: 2_000_000)

private func reading(distance: Int, elapsed: Int) -> TreadmillReading {
    TreadmillReading(speedHundredthsKmh: 300, distanceMeters: distance, kilocalories: distance / 10, elapsedSeconds: elapsed, steps: distance)
}

/// A recorder and the History list's query sharing one context, as they do in the app, with a clock moved by hand.
@MainActor private final class Harness {
    let container = WalkRecorder.makeContainer(inMemory: true)
    var context: ModelContext { container.mainContext }
    var now = t0
    var tracker = WalkTracker()
    lazy var recorder = WalkRecorder(context: context, now: { [unowned self] in now })

    func feed(_ r: TreadmillReading, at time: Date) {
        now = time
        recorder.record(tracker.ingest(r, at: time), tracker: tracker)
    }

    /// Turns the treadmill off and waits long enough for the walk to end.
    func endWalk() {
        tracker.treadmillDisconnected(at: now + 1)
        now += 200
        recorder.record(tracker.tick(now: now), tracker: tracker)
    }

    /// What the History list would show right now.
    func historyRows() throws -> [WalkRow] {
        try context.fetch(HistoryView.walksQuery).map(\.row)
    }
}

@Test @MainActor func historyListsTheWalkInProgress() throws {
    let harness = Harness()
    harness.feed(reading(distance: 100, elapsed: 60), at: t0)
    let rows = try harness.historyRows()
    #expect(rows.count == 1)
    #expect(rows[0].isInProgress)
    #expect(rows[0].distanceMeters == 100)
}

@Test @MainActor func walkInProgressShowsTheLatestNumbersBeforeTheyAreSavedToDisk() throws {
    let harness = Harness()
    harness.feed(reading(distance: 100, elapsed: 60), at: t0)
    // Too soon after the walk started for the recorder to write to disk again.
    harness.feed(reading(distance: 130, elapsed: 70), at: t0 + 2)
    let rows = try harness.historyRows()
    #expect(rows.count == 1)
    #expect(rows[0].distanceMeters == 130)
}

@Test @MainActor func finishedWalkReplacesTheInProgressEntryWithoutADuplicate() throws {
    let harness = Harness()
    harness.feed(reading(distance: 100, elapsed: 60), at: t0)
    let inProgressID = try harness.historyRows()[0].id
    harness.feed(reading(distance: 150, elapsed: 90), at: t0 + 30)
    harness.endWalk()

    let rows = try harness.historyRows()
    #expect(rows.count == 1)
    #expect(rows[0].id == inProgressID)
    #expect(!rows[0].isInProgress)
    #expect(rows[0].distanceMeters == 150)
}

@Test @MainActor func historyListsTheWalkInProgressAboveEarlierWalks() throws {
    let harness = Harness()
    harness.feed(reading(distance: 100, elapsed: 60), at: t0)
    harness.endWalk()
    harness.tracker = WalkTracker()
    harness.feed(reading(distance: 40, elapsed: 20), at: t0 + 1000)

    let rows = try harness.historyRows()
    #expect(rows.map(\.isInProgress) == [true, false])
}
