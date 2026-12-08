import AppKit
import Observation
import SwiftUI

/// The main window's tabs.
enum MainTab: Hashable {
    case now, history, settings
}

/// Which tab the main window shows, and how the app behaves while the window is open.
/// The panel's History & Settings… button sets it to History before opening the window.
@Observable @MainActor final class MainWindowModel {
    var tab = MainTab.history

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
    }
}
