import SwiftUI
import TreadmillCore

/// The sheet for choosing a treadmill or heart rate monitor from the ones nearby.
///
/// Choosing here is the only way a device gets connected. Seeing a device in the list never connects to it.
struct FindDevicesView: View {
    let state: AppState
    let kind: DeviceKind
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DeviceText.findTitle(kind))
                .font(.headline)
            Text(DeviceText.findHint(kind))
                .foregroundStyle(.secondary)
            if let problem = state.bluetooth.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(DeviceText.looking)
                }
            }
            List(state.foundDevices.devices) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.displayName)
                        Text(device.signal.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(DeviceText.chooseButton) {
                        state.choose(device)
                        dismiss()
                    }
                }
            }
            HStack {
                Spacer()
                Button(DeviceText.cancelButton) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 380, height: 320)
        .onAppear { state.startFinding(kind) }
        .onDisappear { state.stopFinding() }
    }
}
