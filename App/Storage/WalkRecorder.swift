import Foundation
import SwiftData
import TreadmillCore

/// Saves walks to the database as the walk tracker reports events.
///
/// This only reads and writes the database. It never talks to the treadmill.
@MainActor
final class WalkRecorder {
    /// The least time between saves, apart from when a walk starts or ends.
    static let saveInterval: TimeInterval = 10

    private let context: ModelContext
    private let now: () -> Date
    private var lastSave: Date?
    private var activeWalk: Walk?

    /// - Parameter now: The clock used to space out saves. Tests replace it.
    init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
    }

    /// Makes the walk database, in memory for tests or at the usual place on disk.
    static func makeContainer(inMemory: Bool) -> ModelContainer {
        let schema = Schema([Walk.self, WalkSampleRecord.self])
        do {
            if inMemory {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            }
            let folder = URL.applicationSupportDirectory.appending(path: "TreadmillController", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try ModelContainer(for: schema, configurations: ModelConfiguration(url: folder.appending(path: "Walks.store")))
        } catch {
            fatalError("Could not open the walk database: \(error)")
        }
    }

    /// The tracker to use after the app starts: the saved one if a walk was in progress, otherwise a new one.
    ///
    /// A restored tracker is marked awake with both devices disconnected, and nothing else about it changes.
    func restoreTracker() -> WalkTracker {
        guard let walk = fetchActiveWalk(), let data = walk.trackerState,
              let state = try? JSONDecoder().decode(WalkTrackerState.self, from: data) else {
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
            walk.trackerState = try? JSONEncoder().encode(tracker.state)
        }
        saveIfDue(force: mustSave)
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
        if (try? context.save()) != nil { lastSave = current }
    }
}
