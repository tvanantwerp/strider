import Foundation
import TreadmillCore

/// Writes the owner's walks to CSV files they can open in a spreadsheet.
@MainActor enum WalkExport {
    /// Writes `walks.csv` and `samples.csv` into `folder`, replacing any files of those names.
    ///
    /// The walk in progress is left out, as in History. Walks are listed oldest first,
    /// and each walk's samples in the order they were taken.
    static func write(_ walks: [Walk], units: UnitSystem, to folder: URL) throws {
        let finished = walks.filter { !$0.isActive }.sorted { $0.startedAt < $1.startedAt }
        let samples = finished.flatMap { walk in
            walk.samples.map(\.sample).sorted { $0.at < $1.at }.map { (walkStart: walk.startedAt, sample: $0) }
        }
        try CSVExporter.walks(finished.map(\.row), units: units)
            .write(to: folder.appending(path: "walks.csv"), atomically: true, encoding: .utf8)
        try CSVExporter.samples(samples)
            .write(to: folder.appending(path: "samples.csv"), atomically: true, encoding: .utf8)
    }
}
