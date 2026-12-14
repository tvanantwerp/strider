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

@Test func settingsDetailSaysWhetherThisCopyUpdatesItself() {
    #expect(Updates.settingsDetail(isAvailable: true) == "Strider installs new versions from GitHub when you say yes.")
    #expect(Updates.settingsDetail(isAvailable: false) == "This copy was built on this Mac, so it doesn't update itself.")
}

@Test @MainActor func reminderShowsInTheRightClickMenuUntilDone() {
    let updates = Updates(feedURL: nil)
    let menu = { StatusItemMenu(mainWindow: MainWindowModel(), updates: updates).makeMenu() }
    updates.reminderNeeded(for: "1.2")
    #expect(updates.waitingVersion == "1.2")
    #expect(menu().items.contains { $0.title == "Install Strider 1.2…" })
    updates.reminderDone()
    #expect(updates.waitingVersion == nil)
    #expect(menu().items.contains { $0.title == "Check for Updates…" })
}

@Test func reminderTexts() {
    #expect(Updates.menuTitle(waitingVersion: nil) == "Check for Updates…")
    #expect(Updates.menuTitle(waitingVersion: "1.2") == "Install Strider 1.2…")
    #expect(Updates.panelText(version: "1.2") == "Strider 1.2 is ready to install.")
}

/// The dot must not be a template image, or the menu bar would paint it white or black like the figure.
@Test @MainActor func updateDotKeepsItsColour() {
    let image = MenuBarLabel.figureWithDot
    #expect(image.isTemplate == false)
    #expect(image.size.width > 0 && image.size.height > 0)
}

@Test func versionTextShowsVersionAndBuild() {
    #expect(Updates.versionText(["CFBundleShortVersionString": "1.2", "CFBundleVersion": "140"]) == "Version 1.2 (build 140)")
    #expect(Updates.versionText(["CFBundleShortVersionString": "1.2"]) == "Version 1.2")
    #expect(Updates.versionText(nil) == "Version ?")
}
