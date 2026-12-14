import SwiftUI
import TreadmillCore

/// The full window: a sidebar of Now, History and Settings, and the chosen screen beside it.
///
/// The sidebar follows `MainWindowModel.tab`, so the panel's Show More… button lands on Now.
struct MainWindow: View {
    let state: AppState
    let settings: AppSettings
    let launchAtLogin: LaunchAtLogin
    let updates: Updates
    @Bindable var model: MainWindowModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.tab) {
                Text("Now").tag(MainTab.now)
                Text("History").tag(MainTab.history)
                Text("Settings").tag(MainTab.settings)
            }
            .navigationSplitViewColumnWidth(min: 120, ideal: 140, max: 200)
        } detail: {
            switch model.tab {
            case .now:
                NowView(state: state, units: settings.units, zones: settings.heartRateZones)
            case .history:
                HistoryView(units: settings.units, zones: settings.heartRateZones)
            case .settings:
                SettingsView(state: state, settings: settings, launchAtLogin: launchAtLogin, updates: updates)
            }
        }
        .frame(minWidth: 600, minHeight: 420)
        .onAppear { model.windowDidOpen() }
        .onDisappear { model.windowDidClose() }
    }
}
