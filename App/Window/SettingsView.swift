import AppKit
import KeyboardShortcuts
import SwiftUI
import TreadmillCore

/// The owner's settings: units, keyboard shortcuts, launch at login, forgetting devices and exporting walks.
///
/// Shown both as the main window's Settings tab and in the app's Settings window.
struct SettingsView: View {
    let state: AppState
    @Bindable var settings: AppSettings
    let launchAtLogin: LaunchAtLogin

    @State private var confirmingForget = false
    @State private var exportMessage: String?

    var body: some View {
        Form {
            Section {
                Picker("Units", selection: $settings.units) {
                    Text("Miles").tag(UnitSystem.imperial)
                    Text("Kilometres").tag(UnitSystem.metric)
                }
                Toggle(isOn: Binding(get: { settings.launchAtLogin }, set: { launchAtLogin.set($0) })) {
                    Text("Launch at login")
                    if !launchAtLogin.canChange {
                        Text("Can't be changed in a simulated run.")
                    }
                }
                .disabled(!launchAtLogin.canChange)
            }

            Section {
                KeyboardShortcuts.Recorder("Speed up", name: .speedUp)
                KeyboardShortcuts.Recorder("Speed down", name: .speedDown)
                KeyboardShortcuts.Recorder("Pause or resume", name: .pauseResume)
                KeyboardShortcuts.Recorder("Start walk", name: .startWalk)
            } header: {
                Text("Keyboard shortcuts")
            } footer: {
                Text("These work whichever app is in front.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent {
                    Button("Forget devices") { confirmingForget = true }
                } label: {
                    Text("Treadmill and strap")
                    Text("Disconnects and looks for them again.")
                }
                LabeledContent {
                    Button("Export CSV…", action: export)
                } label: {
                    Text("Walk history")
                    Text(exportMessage ?? "Saves walks.csv and samples.csv in a folder you choose.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
        .confirmationDialog("Forget the treadmill and strap?", isPresented: $confirmingForget) {
            Button("Forget devices", role: .destructive) { state.forgetDevices() }
        } message: {
            Text("The app disconnects from both and looks for them again.")
        }
    }

    /// Asks for a folder, then writes the walk files there.
    private func export() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder for walks.csv and samples.csv."
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            try WalkExport.write(state.allWalks(), units: settings.units, to: folder)
            exportMessage = "Saved walks.csv and samples.csv in “\(folder.lastPathComponent)”."
        } catch {
            exportMessage = "Couldn't export: \(error.localizedDescription)"
        }
    }
}
