import SwiftUI
import TreadmillCore

/// The sheet for choosing a treadmill or heart rate monitor from the ones nearby.
///
/// Choosing here is the only way a device gets connected. Seeing a device in the list never connects to it.
/// The device already chosen is listed first and marked In use. A device already chosen as the other kind
/// is greyed out and can't be chosen.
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
            List(state.findRows) { row in
                rowView(row)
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

    /// One device in the list. A device already chosen as the other kind is greyed out, with a tooltip saying why.
    @ViewBuilder private func rowView(_ row: FindRow) -> some View {
        let content = HStack {
            VStack(alignment: .leading) {
                Text(row.displayName)
                if let detail = row.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            switch row.status {
            case .inUse:
                Label(DeviceText.inUse, systemImage: "checkmark")
            case .chosenAsOtherKind:
                Text(DeviceText.chosenAsOther(lookingFor: kind))
            case .available:
                Button(DeviceText.chooseButton) {
                    state.choose(row)
                    dismiss()
                }
            }
        }
        // Without this, the divider under the In use row starts at its "In use" label instead of the row's edge.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        if row.status == .chosenAsOtherKind {
            content
                .foregroundStyle(.secondary)
                .help(DeviceText.chosenAsOtherHelp(lookingFor: kind))
        } else {
            content
        }
    }
}
