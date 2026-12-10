import Foundation
import os

/// Brings the owner's settings and walks over from when the app was called Treadmill Controller.
///
/// The rename gave the app a new ID and a new data folder, and macOS files settings under the app's ID.
/// Without this, the first launch as Strider would start with no settings and an empty history.
/// The old copies are left in place, as a backup.
enum OldNameMigration {
    /// The app's ID before the rename, which its settings are filed under.
    static let oldDefaultsDomain = "local.treadmill-controller"
    /// Set once the old settings have been looked at, so they're only ever copied once.
    static let doneKey = "copiedFromTreadmillController"

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "migration")

    /// Copies the old settings and walks, if this is the first launch since the rename.
    @MainActor static func runAtLaunch() {
        copySettings(from: UserDefaults.standard.persistentDomain(forName: oldDefaultsDomain), into: .standard)
        copyWalks(from: WalkRecorder.oldStoreFolder, to: WalkRecorder.storeFolder)
    }

    /// Copies `old` into `defaults`, unless that was already done.
    ///
    /// Leaves out the flag that says the login item was set up. The old login item belongs to the old app,
    /// so Strider must add its own if "Launch at login" is on.
    static func copySettings(from old: [String: Any]?, into defaults: UserDefaults) {
        guard !defaults.bool(forKey: doneKey) else { return }
        for (key, value) in old ?? [:] where key != "loginItemSetUp" {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: doneKey)
    }

    /// Copies the old walk folder to `newFolder`, unless `newFolder` already exists.
    static func copyWalks(from oldFolder: URL, to newFolder: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: oldFolder.path), !files.fileExists(atPath: newFolder.path) else { return }
        do {
            try files.copyItem(at: oldFolder, to: newFolder)
        } catch {
            log.error("Could not copy the walks from \(oldFolder.path): \(error)")
        }
    }
}
