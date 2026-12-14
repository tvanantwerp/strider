import AppKit
import Observation
import SwiftUI

/// The main window's tabs.
enum MainTab: Hashable {
    case now, history, settings
}

/// Which tab the main window shows, and how the app behaves while the window is open.
/// It starts on Now, and the panel's Show More… button always opens it on Now.
@Observable @MainActor final class MainWindowModel {
    var tab = MainTab.now {
        didSet {
            if oldValue == .settings, tab != .settings { onLeaveSettings?() }
        }
    }

    /// Runs when the Settings screen goes away: when the window closes, or when another tab takes its place
    /// (the panel's Show More… can do that while the Find sheet is open). The app uses it to stop any search
    /// for devices, so a search can't keep running after its sheet is gone.
    @ObservationIgnored var onLeaveSettings: (() -> Void)?

    /// SwiftUI's action for opening the main window. Only views can read it, so the menu bar label hands it
    /// over when it appears. The right-click menu and the app menu then open the window through `show(_:)`.
    @ObservationIgnored var openWindow: OpenWindowAction?

    /// Brings the main window to the front, showing the given tab.
    func show(_ tab: MainTab) {
        self.tab = tab
        openWindow?(id: "main")
        NSApp.activate()
    }

    /// While the main window is open the app acts like any other: its name and menus sit in the menu bar
    /// and it has an icon in the Dock.
    func windowDidOpen() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    /// With the main window closed, the app goes back to living only in the menu bar.
    func windowDidClose() {
        NSApp.setActivationPolicy(.accessory)
        onLeaveSettings?()
    }
}
