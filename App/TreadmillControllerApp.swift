import SwiftUI

/// The menu bar app. For now it only shows the walking figure and a placeholder panel.
@main
struct TreadmillControllerApp: App {
    var body: some Scene {
        MenuBarExtra {
            Text("Treadmill Controller")
                .padding()
        } label: {
            Image(systemName: "figure.walk")
        }
        .menuBarExtraStyle(.window)
    }
}
