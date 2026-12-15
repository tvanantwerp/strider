import AppKit
import SwiftData
import SwiftUI
import TreadmillCore

/// The menu bar app: the walking figure and live numbers in the menu bar, the panel under it,
/// and the main window for history and settings.
@main
struct StriderApp: App {
    @State private var settings: AppSettings
    @State private var state: AppState
    @State private var mainWindow: MainWindowModel
    @State private var updates: Updates
    private let launchAtLogin: LaunchAtLogin
    private let container: ModelContainer
    private let statusItemMenu: StatusItemMenu

    /// Builds the app state and starts the link to the treadmill and strap.
    ///
    /// Unit tests run inside this app, so while they do it uses a simulated link that never ticks
    /// and an in-memory store: tests must never ask for Bluetooth or touch the owner's walks.
    /// `-simulate YES` also keeps its pretend walks in memory, out of the owner's history, and never saves a settings change.
    /// Neither kind of run touches the owner's login items or copies anything from the app's old name,
    /// and tests don't take over the keyboard shortcuts.
    init() {
        let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isHostingTests && !SimulatedLink.isRequested {
            OldNameMigration.runAtLaunch()
        }
        // macOS adds Start Dictation and Emoji & Symbols to every app's Edit menu unless told not to.
        UserDefaults.standard.register(defaults: [
            "NSDisabledDictationMenuItem": true,
            "NSDisabledCharacterPaletteMenuItem": true,
        ])
        let settings = AppSettings(savesChanges: !isHostingTests && !SimulatedLink.isRequested)
        let link: DeviceLink
        if isHostingTests {
            link = SimulatedLink(tickInterval: nil)
        } else if SimulatedLink.isRequested {
            // A simulated run starts with the first pretend devices chosen. These settings aren't saved.
            for kind in DeviceKind.allCases {
                let first = SimulatedLink.pretendDevices(kind)[0]
                settings[device: kind] = SavedDevice(id: first.id, name: first.name)
            }
            link = SimulatedLink(
                offAfterSeconds: SimulatedLink.requestedOffAfterSeconds,
                stopAfterSeconds: SimulatedLink.requestedStopAfterSeconds,
                strapOffAfterSeconds: SimulatedLink.requestedStrapOffAfterSeconds,
                treadmillSendsSteps: SimulatedLink.requestedTreadmillSteps(),
                strapSendsSteps: SimulatedLink.requestedStrapSteps(),
                treadmillID: settings.treadmill?.id,
                heartRateMonitorID: settings.heartRateMonitor?.id
            )
        } else {
            link = BluetoothLink(treadmillID: settings.treadmill?.id, heartRateMonitorID: settings.heartRateMonitor?.id)
        }
        let keepsWalksInMemory = isHostingTests || SimulatedLink.isRequested
        let container = WalkRecorder.makeContainer(inMemory: keepsWalksInMemory)
        // The recorder writes through the same context the window reads, so History updates as soon as a walk
        // ends. Autosave is off so the recorder alone decides when to write to disk.
        container.mainContext.autosaveEnabled = false
        let recorder = WalkRecorder(context: container.mainContext, carryOverDefaults: keepsWalksInMemory ? nil : .standard)
        // Quitting mid-walk leaves the belt running, and the next launch carries on the same walk.
        // Saving here keeps the seconds since the last regular save.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { recorder.saveNow() }
        }

        let state = AppState(link: link, recorder: recorder, settings: settings)
        let loginItem: LoginItemService? = isHostingTests || SimulatedLink.isRequested ? nil : MainAppLoginItem()
        let launchAtLogin = LaunchAtLogin(settings: settings, service: loginItem)
        launchAtLogin.setUpAtLaunch()
        let mainWindow = MainWindowModel()
        mainWindow.stopFindingWhenSettingsGoesAway(for: state)
        // Tests and simulated runs must never offer to replace the app with a release.
        let updates = Updates(feedURL: isHostingTests || SimulatedLink.isRequested ? nil : Updates.bundledFeedURL)
        if SimulatedLink.isRequested, let version = SimulatedLink.requestedUpdateVersion {
            updates.reminderNeeded(for: version)
        }
        let statusItemMenu = StatusItemMenu(mainWindow: mainWindow, updates: updates)
        if !isHostingTests {
            state.connectShortcuts()
            statusItemMenu.install()
        }

        self.container = container
        self.launchAtLogin = launchAtLogin
        self.statusItemMenu = statusItemMenu
        _mainWindow = State(initialValue: mainWindow)
        _updates = State(initialValue: updates)
        _settings = State(initialValue: settings)
        _state = State(initialValue: state)
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(state: state, settings: settings, mainWindow: mainWindow, updates: updates)
        } label: {
            MenuBarLabel(state: state, settings: settings, mainWindow: mainWindow, updates: updates)
        }
        .menuBarExtraStyle(.window)

        Window("Strider", id: "main") {
            MainWindow(state: state, settings: settings, launchAtLogin: launchAtLogin, updates: updates, model: mainWindow)
        }
        .defaultLaunchBehavior(.suppressed)
        .modelContainer(container)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.checkNow() }
                    .disabled(!updates.canCheckNow)
            }
            // The app menu's Settings… opens the main window's Settings tab, so settings live in one place.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { mainWindow.show(.settings) }
                    .keyboardShortcut(",")
            }
            // Nothing in the app needs an Edit menu: there's nothing to undo, and the text boxes are tiny.
            CommandGroup(replacing: .undoRedo) {}
            CommandGroup(replacing: .pasteboard) {}
            CommandGroup(replacing: .textEditing) {}
        }
    }
}
