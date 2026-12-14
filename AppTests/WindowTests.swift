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

/// Counts how often the main window says the Find search should stop.
@MainActor private final class StopCounter {
    var count = 0
}

/// The Find sheet only opens from Settings, but closing the window stops any search whatever tab is showing.
@Test @MainActor func closingTheMainWindowStopsFindingOnAnyTab() {
    for tab in [MainTab.now, .history, .settings] {
        let model = MainWindowModel(); let stops = StopCounter()
        model.tab = tab
        model.onLeaveSettings = { stops.count += 1 }
        model.windowDidClose()
        #expect(stops.count == 1)
    }
}

@Test @MainActor func leavingTheSettingsTabStopsFinding() {
    let model = MainWindowModel(); let stops = StopCounter()
    model.onLeaveSettings = { stops.count += 1 }
    model.tab = .settings
    model.show(.now)
    #expect(stops.count == 1)
}

@Test @MainActor func movingBetweenOtherTabsLeavesFindingAlone() {
    let model = MainWindowModel(); let stops = StopCounter()
    model.onLeaveSettings = { stops.count += 1 }
    model.tab = .history
    model.tab = .now
    model.tab = .settings
    model.tab = .settings
    #expect(stops.count == 0)
}
