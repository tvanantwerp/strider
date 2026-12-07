import Observation

/// The main window's tabs.
enum MainTab: Hashable {
    case now, history, settings
}

/// Which tab the main window shows. The panel's History & Settings… button sets it to History before opening the window.
@Observable @MainActor final class MainWindowModel {
    var tab = MainTab.history
}
