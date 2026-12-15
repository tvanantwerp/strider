import AppKit
import KeyboardShortcuts
import SwiftUI
import TreadmillCore

/// The owner's settings: units, heart-rate zones, keyboard shortcuts, launch at login, choosing devices,
/// exporting walks and updates.
///
/// Shown as the main window's Settings tab, which the app menu's Settings… also opens.
struct SettingsView: View {
    let state: AppState
    @Bindable var settings: AppSettings
    let launchAtLogin: LaunchAtLogin
    @Bindable var updates: Updates

    @State private var findingKind: DeviceKind?
    /// The device the Forget confirmation asks about.
    @State private var forgettingKind = DeviceKind.treadmill
    @State private var isConfirmingForget = false
    @State private var exportMessage: String?
    @State private var copiedDeviceInfo = false
    /// Counts Copy Device Info clicks, so each one shows "Copied." for a few seconds afresh.
    @State private var deviceInfoCopies = 0

    /// How long the line under Copy Device Info says it was copied.
    private static let copiedShownFor: Duration = .seconds(4)

    var body: some View {
        Form {
            Section {
                ForEach(DeviceKind.allCases) { kind in
                    deviceRow(kind)
                }
                LabeledContent {
                    Button(DeviceText.copyInfoButton) {
                        Clipboard.copy(state.deviceInfoText())
                        deviceInfoCopies += 1
                    }
                } label: {
                    Text(DeviceText.copyInfoTitle)
                    Text(DeviceText.copyInfoDetail(copied: copiedDeviceInfo))
                }
                .task(id: deviceInfoCopies) {
                    guard deviceInfoCopies > 0 else { return }
                    copiedDeviceInfo = true
                    do {
                        try await Task.sleep(for: Self.copiedShownFor)
                        copiedDeviceInfo = false
                    } catch {}
                }
            } header: {
                Text(DeviceText.devicesHeading)
            }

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
                heartRateField("Age", value: $settings.age, unit: "years")
                heartRateField("Max heart rate", value: $settings.maxHeartRate, unit: "bpm")
                heartRateField("Resting heart rate", value: $settings.restingHeartRate, unit: "bpm")
            } header: {
                Text("Heart rate zones")
            } footer: {
                Text(settings.heartRateZones.settingsSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
                    Button("Export CSV…", action: export)
                } label: {
                    Text("Walk history")
                    Text(exportMessage ?? "Saves walks.csv and samples.csv in a folder you choose.")
                }
            }

            Section {
                LabeledContent {
                    Button("Check Now") { updates.checkNow() }
                        .disabled(!updates.canCheckNow)
                } label: {
                    Text(Updates.versionText(Bundle.main.infoDictionary))
                    Text(updates.settingsDetail)
                }
                Toggle("Check for updates every day", isOn: $updates.checksAutomatically)
                    .disabled(!updates.isAvailable)
            } header: {
                Text("Updates")
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
        .sheet(item: $findingKind) { kind in
            FindDevicesView(state: state, kind: kind)
        }
        .confirmationDialog(
            DeviceText.forgetQuestion(forgettingKind),
            isPresented: $isConfirmingForget,
            presenting: forgettingKind
        ) { kind in
            Button(DeviceText.forgetButton, role: .destructive) { state.forget(kind) }
        } message: { _ in
            Text(DeviceText.forgetExplanation)
        }
    }

    /// One row for choosing, or forgetting, the treadmill or the heart rate monitor.
    private func deviceRow(_ kind: DeviceKind) -> some View {
        let connected = kind == .treadmill ? state.treadmillConnected : state.strapConnected
        return LabeledContent {
            HStack {
                Button(DeviceText.findButton) { findingKind = kind }
                Button(DeviceText.forgetButton) {
                    forgettingKind = kind
                    isConfirmingForget = true
                }
                .disabled(settings[device: kind] == nil)
            }
        } label: {
            Text(kind.title)
            Text(DeviceText.rowDetail(kind: kind, saved: settings[device: kind], connected: connected))
        }
    }

    /// A number box that can be left empty, with its unit after it.
    private func heartRateField(_ title: String, value: Binding<Int?>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: value, format: .number.grouping(.never), prompt: Text("Not set"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .leading)
            }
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

extension HeartRateZones {
    /// One or two sentences for the Settings footer saying which max heart rate the zones use and why.
    var settingsSummary: String {
        let max: String
        switch source {
        case .enteredMax:
            max = "Using your max heart rate of \(maxHeartRate) bpm"
        case .age:
            max = "Using a max heart rate of \(maxHeartRate) bpm, estimated from your age"
        case .assumedAge(let age):
            max = "Using a max heart rate of \(maxHeartRate) bpm, estimated for a \(age)-year-old"
        }
        let resting = restingHeartRate.map { " and your resting heart rate of \($0) bpm" } ?? ""
        var hint = ""
        if case .assumedAge = source {
            hint = " Enter your age or max heart rate for zones that fit you."
        }
        return max + resting + "." + hint
    }
}
