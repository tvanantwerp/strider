import Foundation
import os
import SwiftData
import TreadmillCore

/// Saves walks to the database as the walk tracker reports events.
///
/// Between walks it also keeps where the last walk left off, in `UserDefaults` rather than the
/// database, so an older copy of the app can still open the database.
///
/// This only reads and writes saved data. It never talks to the treadmill.
@MainActor
final class WalkRecorder {
    /// The least time between saves, apart from when a walk starts or ends.
    static let saveInterval: TimeInterval = 10

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "storage")

    /// Where `carryOverDefaults` keeps where the last walk left off.
    static let carryOverKey = "walkCarryOver"

    private let context: ModelContext
    private let now: () -> Date
    private let carryOverDefaults: UserDefaults?
    private var lastSave: Date?
    private var activeWalk: Walk?
    /// What `carryOverDefaults` holds, so it is written only when it changes.
    private var savedCarryOver: SessionCarryOver?

    /// - Parameters:
    ///   - now: The clock used to space out saves. Tests replace it.
    ///   - carryOverDefaults: Where to keep where the last walk left off across launches. Nil keeps it only in memory,
    ///     for tests and simulated runs.
    init(context: ModelContext, now: @escaping () -> Date = Date.init, carryOverDefaults: UserDefaults? = nil) {
        self.context = context
        self.now = now
        self.carryOverDefaults = carryOverDefaults
        savedCarryOver = carryOverDefaults?.data(forKey: Self.carryOverKey)
            .flatMap { try? JSONDecoder().decode(SessionCarryOver.self, from: $0) }
    }

    /// The folder that holds the walk database.
    static let storeFolder = URL.applicationSupportDirectory.appending(path: "Strider", directoryHint: .isDirectory)

    /// Where the walk database was kept before the app was renamed Strider.
    static let oldStoreFolder = URL.applicationSupportDirectory.appending(path: "TreadmillController", directoryHint: .isDirectory)

    /// Makes the walk database, in memory for tests or at the usual place on disk.
    static func makeContainer(inMemory: Bool) -> ModelContainer {
        let schema = Schema([Walk.self, WalkSampleRecord.self])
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

    /// The tracker to use after the app starts: the saved one if a walk was in progress, otherwise a
    /// new one that knows where the last walk left off.
    ///
    /// A restored tracker is marked awake with both devices disconnected, and nothing else about it changes.
    func restoreTracker() -> WalkTracker {
        guard let walk = fetchActiveWalk() else {
            var tracker = WalkTracker()
            tracker.carryOver = savedCarryOver
            return tracker
        }
        guard let data = walk.trackerState,
              let state = try? JSONDecoder().decode(WalkTrackerState.self, from: data) else {
            abandon(walk)
            return WalkTracker()
        }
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
        }
        keepCarryOver(tracker.carryOver)
        saveIfDue(force: mustSave)
    }

    /// Writes where the last walk left off, if it changed. Clears it once a walk starts.
    private func keepCarryOver(_ carryOver: SessionCarryOver?) {
        guard carryOver != savedCarryOver, let carryOverDefaults else { return }
        if let carryOver, let data = try? JSONEncoder().encode(carryOver) {
            carryOverDefaults.set(data, forKey: Self.carryOverKey)
        } else {
            carryOverDefaults.removeObject(forKey: Self.carryOverKey)
        }
        savedCarryOver = carryOver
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
