import SwiftUI
import TreadmillCore

/// What sits in the menu bar: the walking figure, plus the speed and distance while a walk is in progress.
struct MenuBarLabel: View {
    let state: AppState
    let settings: AppSettings
    let mainWindow: MainWindowModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if state.beltState == .idle {
                Image(systemName: "figure.walk")
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "figure.walk")
                    Text(WalkFormat.menuBar(
                        speedHundredthsKmh: state.latest?.speedHundredthsKmh ?? 0,
                        distanceMeters: state.totals?.distanceMeters ?? 0,
                        units: settings.units
                    ))
                    .monospacedDigit()
                }
            }
        }
        .onAppear { mainWindow.openWindow = openWindow }
    }
}
