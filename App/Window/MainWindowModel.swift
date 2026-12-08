import Observation

/// The main window's tabs.
enum MainTab: Hashable {
    case now, history, settings
}

/// Which tab the main window shows. It starts on Now.
@Observable @MainActor final class MainWindowModel {
    var tab = MainTab.now

    /// Turns the window back to Now. The panel's History & Settings… button calls this before opening the window,
    /// so the window always opens on Now, even if it was left on another tab.
    func showNow() {
        tab = .now
    }
}
