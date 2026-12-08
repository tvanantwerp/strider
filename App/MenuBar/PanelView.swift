import AppKit
import SwiftUI
import TreadmillCore

/// The panel that opens from the menu bar: the live walk numbers, the speed and start/pause buttons,
/// and whether the treadmill and strap are connected.
///
/// Every button calls `AppState`. Nothing here talks to the treadmill directly.
struct PanelView: View {
    let state: AppState
    let settings: AppSettings
    let mainWindow: MainWindowModel

    @Environment(\.openWindow) private var openWindow

    private var units: UnitSystem { settings.units }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            speedRow
            stats
                .padding(.top, 10)
            Divider()
                .padding(.vertical, 10)
            buttons
            if let message = state.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            footer
                .padding(.top, 10)
        }
        .padding(12)
        .frame(width: 290)
    }

    private var speedRow: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(units.formatSpeed(hundredthsKmh: state.latest?.speedHundredthsKmh ?? 0))
                    .font(.system(size: 34, weight: .semibold))
                    .tracking(-0.5)
                    .monospacedDigit()
                Text(units.speedLabel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    Task { await state.speedDown() }
                } label: {
                    Text("−").frame(minWidth: 14)
                }
                .accessibilityLabel("Slow down")
                Button {
                    Task { await state.speedUp() }
                } label: {
                    Text("+").frame(minWidth: 14)
                }
                .accessibilityLabel("Speed up")
            }
            .controlSize(.large)
            .disabled(state.beltState != .moving)
        }
    }

    private var stats: some View {
        let totals = state.totals
        return Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                stat("Time") { Text(WalkFormat.clock(seconds: totals?.movingSeconds ?? 0)) }
                stat("Distance") {
                    Text("\(units.formatDistance(meters: totals?.distanceMeters ?? 0)) \(units.distanceLabel)")
                }
            }
            GridRow {
                stat("Steps") {
                    HStack(spacing: 4) {
                        Text(WalkFormat.steps(totals?.steps.shown ?? 0))
                        if totals?.steps.disagreed == true {
                            Text("⚠︎")
                                .foregroundStyle(.orange)
                                .help("The strap and the treadmill counted steps more than 10% apart, so this is the treadmill's count.")
                        }
                    }
                }
                stat("Heart rate") {
                    if let heartRate = state.heartRate {
                        HStack(spacing: 4) {
                            Text("♥").foregroundStyle(.pink)
                            Text("\(heartRate)")
                        }
                    } else {
                        Text("—")
                    }
                }
            }
        }
    }

    /// One of the four numbers in the grid, with its name above it.
    private func stat(_ name: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name.uppercased())
                .font(.system(size: 11))
                .tracking(0.3)
                .foregroundStyle(.secondary)
            value()
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        HStack {
            Button(state.beltState.primaryActionTitle) {
                Task { await state.primaryAction() }
            }
            .buttonStyle(SolidButtonStyle(color: state.beltState.primaryActionColor))
            Spacer()
            Button("History & Settings…") {
                mainWindow.tab = .history
                openWindow(id: "main")
                NSApp.activate()
            }
        }
        .controlSize(.large)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            connection("Treadmill", connected: state.treadmillConnected)
            connection("HRM-Pro+", connected: state.strapConnected)
            Spacer()
            Button("Quit") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("q")
            .help("Quit Treadmill Controller. The treadmill keeps going, and a walk in progress carries on when you open the app again.")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
    }

    /// A green dot when the device is connected, grey when not, and its name.
    private func connection(_ name: String, connected: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connected ? Color.green : Color.gray.opacity(0.6))
                .frame(width: 7, height: 7)
            Text(name)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(connected ? "connected" : "not connected")")
    }
}

extension BeltState {
    /// The panel's main button text: Start when idle, Pause while moving, Resume while paused.
    var primaryActionTitle: String {
        switch self {
        case .idle: "Start"
        case .moving: "Pause"
        case .paused: "Resume"
        }
    }

    /// The panel's main button color: red for Pause, green for Start and Resume,
    /// so the button also hints at whether the belt is moving.
    var primaryActionColor: Color {
        switch self {
        case .idle, .paused: Self.goGreen
        case .moving: .red
        }
    }

    /// A deeper green than the system one, so the button's white text stays easy to read.
    static let goGreen = Color(red: 0.14, green: 0.54, blue: 0.24)
}

/// A capsule button filled with one solid color and white text.
///
/// The built-in prominent style washed red out to a pale pink in the panel, so this draws the color itself.
private struct SolidButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}
