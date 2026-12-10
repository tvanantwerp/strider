import Foundation
import Testing
@testable import Strider

/// A fresh, empty defaults suite that is deleted when the test ends.
private func withThrowawayDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "OldNameMigrationTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

/// A fresh, empty folder that is deleted when the test ends.
private func withThrowawayFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "OldNameMigrationTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

@Test func copiesOldSettingsExceptTheLoginItemFlag() {
    withThrowawayDefaults { defaults in
        let old: [String: Any] = ["units": "metric", "age": 35, "launchAtLogin": true, "loginItemSetUp": true]
        OldNameMigration.copySettings(from: old, into: defaults)
        #expect(defaults.string(forKey: "units") == "metric")
        #expect(defaults.integer(forKey: "age") == 35)
        #expect(defaults.bool(forKey: "launchAtLogin") == true)
        #expect(defaults.object(forKey: "loginItemSetUp") == nil)
        #expect(defaults.bool(forKey: OldNameMigration.doneKey) == true)
    }
}

@Test func copiesOldSettingsOnlyOnce() {
    withThrowawayDefaults { defaults in
        OldNameMigration.copySettings(from: ["units": "metric"], into: defaults)
        defaults.set("imperial", forKey: "units")
        OldNameMigration.copySettings(from: ["units": "metric"], into: defaults)
        #expect(defaults.string(forKey: "units") == "imperial")
    }
}

@Test func withoutOldSettingsOnlyMarksTheCopyDone() {
    withThrowawayDefaults { defaults in
        OldNameMigration.copySettings(from: nil, into: defaults)
        #expect(defaults.object(forKey: "units") == nil)
        #expect(defaults.bool(forKey: OldNameMigration.doneKey) == true)
    }
}

@Test func copiesTheOldWalkFolder() throws {
    try withThrowawayFolder { root in
        let old = root.appending(path: "TreadmillController")
        let new = root.appending(path: "Strider")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("walks".utf8).write(to: old.appending(path: "Walks.store"))

        OldNameMigration.copyWalks(from: old, to: new)

        #expect(try Data(contentsOf: new.appending(path: "Walks.store")) == Data("walks".utf8))
        #expect(FileManager.default.fileExists(atPath: old.appending(path: "Walks.store").path))
    }
}

@Test func leavesAnExistingWalkFolderAlone() throws {
    try withThrowawayFolder { root in
        let old = root.appending(path: "TreadmillController")
        let new = root.appending(path: "Strider")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appending(path: "Walks.store"))
        try Data("new".utf8).write(to: new.appending(path: "Walks.store"))

        OldNameMigration.copyWalks(from: old, to: new)

        #expect(try Data(contentsOf: new.appending(path: "Walks.store")) == Data("new".utf8))
    }
}

@Test func withoutAnOldWalkFolderCreatesNothing() throws {
    try withThrowawayFolder { root in
        let new = root.appending(path: "Strider")
        OldNameMigration.copyWalks(from: root.appending(path: "TreadmillController"), to: new)
        #expect(!FileManager.default.fileExists(atPath: new.path))
    }
}
