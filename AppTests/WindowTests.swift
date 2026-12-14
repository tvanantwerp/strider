import AppKit
import Foundation
import Testing
import TreadmillCore
@testable import Strider

@Test @MainActor func copyPutsJustTheDistanceOnTheClipboard() {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("StriderTests.copy"))
    defer { pasteboard.releaseGlobally() }
    Clipboard.copy(WalkFormat.copyText(distanceMeters: 130, units: .imperial), to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "0.08")
}

@Test func savedSamplesTurnBackIntoWalkSamples() {
    let sample = WalkSample(at: Date(timeIntervalSince1970: 5), speedHundredthsKmh: 400, distanceMeters: 30,
                            treadmillSteps: 50, heartRate: 98, cadence: 49)
    #expect(WalkSampleRecord(sample).sample == sample)
}

@Test @MainActor func mainWindowStartsOnNow() {
    #expect(MainWindowModel().tab == .now)
}

@Test @MainActor func showingNowTurnsTheWindowBackToNow() {
    let model = MainWindowModel()
    model.tab = .settings
    model.show(.now)
    #expect(model.tab == .now)
}

/// The app menu handles ⌘Q, both from the panel and while the main window is in front.
@Test @MainActor func appMenuQuitsWithCommandQ() {
    let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
    let quit = items.first { $0.action == #selector(NSApplication.terminate(_:)) }
    #expect(quit?.keyEquivalent == "q")
    #expect(quit?.keyEquivalentModifierMask == .command)
}

@Test @MainActor func rightClickMenuOffersEachViewThenUpdatesThenQuit() {
    let menu = StatusItemMenu(mainWindow: MainWindowModel(), updates: Updates(feedURL: nil)).makeMenu()
    #expect(menu.items.map(\.title) == ["Now", "History", "Settings…", "", "Check for Updates…", "", "Quit Strider"])
    #expect(menu.items.prefix(3).map { $0.representedObject as? MainTab } == [.now, .history, .settings])
    #expect(menu.items.last?.action == #selector(NSApplication.terminate(_:)))
}

/// A copy that can't update itself shows Check for Updates… greyed out rather than offering something that does nothing.
@Test @MainActor func rightClickMenuGreysOutUpdatesWhenTheyAreOff() {
    let menu = StatusItemMenu(mainWindow: MainWindowModel(), updates: Updates(feedURL: nil)).makeMenu()
    let check = menu.items.first { $0.title == "Check for Updates…" }
    #expect(check?.isEnabled == false)
}
