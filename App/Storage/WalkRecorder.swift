import Foundation
import os
import SwiftData
import TreadmillCore

/// Saves walks to the database as the walk tracker reports events.
///
/// This only reads and writes the database. It never talks to the treadmill.
@MainActor
final class WalkRecorder {
    /// The least time between saves, apart from when a walk starts or ends.
    static let saveInterval: TimeInterval = 10

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "storage")

    private let context: ModelContext
    private let now: () -> Date
    private var lastSave: Date?
    private var activeWalk: Walk?
    /// The tracker state last written while no walk was in progress, so it isn't rewritten when nothing changed.
    private var savedBetweenWalks: WalkTrackerState?

    /// - Parameter now: The clock used to space out saves. Tests replace it.
    init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
    }

    /// The folder that holds the walk database.
    static let storeFolder = URL.applicationSupportDirectory.appending(path: "Strider", directoryHint: .isDirectory)

    /// Where the walk database was kept before the app was renamed Strider.
    static let oldStoreFolder = URL.applicationSupportDirectory.appending(path: "TreadmillController", directoryHint: .isDirectory)

    /// Every kind of record kept in the walk database.
    static let schema = Schema([Walk.self, WalkSampleRecord.self, TrackerBetweenWalks.self])

    /// Makes the walk database, in memory for tests or at the usual place on disk.
    static func makeContainer(inMemory: Bool) -> ModelContainer {
        let schema = Self.schema
        do {
            if inMemory {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            }
            try FileManager.default.createDirectory(at: storeFolder, withIntermediateDirectories: true)
            return try ModelContainer(for: schema, configurations: ModelConfiguration(url: storeFolder.appending(path: "Walks.store")))
        } catch {
            fatalError("Could not open the walk database: \(error)")
        }
    }

    /// The tracker to use after the app starts: the saved one if a walk was in progress, otherwise
    /// the one saved between walks, otherwise a new one.
    ///
    /// A restored tracker is marked awake with both devices disconnected, and nothing else about it changes.
    func restoreTracker() -> WalkTracker {
        guard let walk = fetchActiveWalk() else { return restoreTrackerBetweenWalks() }
        guard let data = walk.trackerState,
              let state = try? JSONDecoder().decode(WalkTrackerState.self, from: data) else {
            abandon(walk)
            return WalkTracker()
        }
        var tracker = WalkTracker(state: state)
        tracker.restoredAfterRelaunch(at: now())
        return tracker
    }

    /// The tracker saved while no walk was in progress, or a new one if there is none or it can't be read.
    private func restoreTrackerBetweenWalks() -> WalkTracker {
        guard let data = fetchBetweenWalks()?.trackerState,
              let state = try? JSONDecoder().decode(WalkTrackerState.self, from: data) else { return WalkTracker() }
        var tracker = WalkTracker(state: state)
        tracker.restoredAfterRelaunch(at: now())
        return tracker
    }

    /// Saves what the tracker just reported.
    ///
    /// Call this after each time the tracker handles a reading or a clock tick, passing the events it returned.
    func record(_ events: [WalkEvent], tracker: WalkTracker) {
        var mustSave = false
        for event in events {
            switch event {
            case .started(let at):
                let walk = Walk(startedAt: at)
                context.insert(walk)
                activeWalk = walk
                mustSave = true
            case .sample(let sample):
                if let walk = fetchActiveWalk() {
                    let record = WalkSampleRecord(sample)
                    context.insert(record)
                    record.walk = walk
                }
            case .ended(let totals):
                finish(with: totals)
                mustSave = true
            }
        }
        if let walk = fetchActiveWalk(), let totals = tracker.totals {
            walk.apply(totals)
            do {
                walk.trackerState = try JSONEncoder().encode(tracker.state)
            } catch {
                Self.log.error("Could not encode the tracker state; keeping the previous one: \(error)")
            }
        } else if !tracker.isActive {
            keepBetweenWalks(tracker.state)
        }
        saveIfDue(force: mustSave)
    }

    /// Writes anything not yet saved straight away, without waiting for the usual gap between saves.
    ///
    /// The app calls this as it quits, so the last few seconds of a walk in progress aren't lost.
    func saveNow() {
        saveIfDue(force: true)
    }

    /// Every saved walk, newest first.
    func allWalks() -> [Walk] {
        let newestFirst = SortDescriptor(\Walk.startedAt, order: .reverse)
        return (try? context.fetch(FetchDescriptor<Walk>(sortBy: [newestFirst]))) ?? []
    }

    /// Closes the active walk, or removes it if it never covered any distance.
    private func finish(with totals: WalkTotals) {
        guard let walk = fetchActiveWalk() else { return }
        activeWalk = nil
        if totals.distanceMeters == 0 {
            context.delete(walk)
            return
        }
        walk.apply(totals)
        walk.isActive = false
        walk.endedAt = now()
        walk.trackerState = nil
    }

    /// Closes an active walk whose saved tracker state can't be used, so it can't be mistaken for the live walk.
    ///
    /// It ends at its last sample, or at its start if it has none, and is deleted if it covered no distance.
    private func abandon(_ walk: Walk) {
        activeWalk = nil
        if walk.distanceMeters == 0 {
            context.delete(walk)
        } else {
            walk.isActive = false
            walk.endedAt = walk.samples.map(\.at).max() ?? walk.startedAt
            walk.trackerState = nil
        }
        saveIfDue(force: true)
    }

    /// Writes the tracker's state while no walk is in progress, if it changed.
    private func keepBetweenWalks(_ state: WalkTrackerState) {
        guard state != savedBetweenWalks else { return }
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            Self.log.error("Could not encode the tracker state between walks: \(error)")
            return
        }
        if let saved = fetchBetweenWalks() {
            saved.trackerState = data
        } else {
            context.insert(TrackerBetweenWalks(trackerState: data))
        }
        savedBetweenWalks = state
    }

    private func fetchBetweenWalks() -> TrackerBetweenWalks? {
        var query = FetchDescriptor<TrackerBetweenWalks>()
        query.fetchLimit = 1
        return try? context.fetch(query).first
    }

    private func fetchActiveWalk() -> Walk? {
        if let activeWalk { return activeWalk }
        var query = FetchDescriptor<Walk>(predicate: #Predicate { $0.isActive })
        query.fetchLimit = 1
        activeWalk = try? context.fetch(query).first
        return activeWalk
    }

    private func saveIfDue(force: Bool) {
        let current = now()
        if !force, let lastSave, current.timeIntervalSince(lastSave) < Self.saveInterval { return }
        do {
            try context.save()
            lastSave = current
        } catch {
            Self.log.error("Could not save walks: \(error)")
        }
    }
}
