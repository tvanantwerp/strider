import AppKit
import Testing
@testable import Strider

@Test @MainActor func noFeedMeansNoUpdater() {
    for feed in [nil, ""] as [String?] {
        let updates = Updates(feedURL: feed)
        #expect(updates.isAvailable == false)
        #expect(updates.canCheckNow == false)
        #expect(updates.checksAutomatically == false)
        #expect(updates.settingsDetail == "This copy was built on this Mac, so it doesn't update itself.")
    }
}

/// The app menu offers Check for Updates…, greyed out here because unit tests run inside the app
/// and it must leave the updater off while they do.
@Test @MainActor func appMenuHasCheckForUpdatesTurnedOffWhileTesting() {
    let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
    let check = items.first { $0.title == "Check for Updates…" }
    #expect(check != nil)
    #expect(check?.isEnabled == false)
}

@Test func versionTextShowsVersionAndBuild() {
    #expect(Updates.versionText(["CFBundleShortVersionString": "1.2", "CFBundleVersion": "140"]) == "Version 1.2 (build 140)")
    #expect(Updates.versionText(["CFBundleShortVersionString": "1.2"]) == "Version 1.2")
    #expect(Updates.versionText(nil) == "Version ?")
}
