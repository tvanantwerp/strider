import SwiftUI

/// A number with its name in small capitals above it, as in the menu bar panel.
struct StatCell<Value: View>: View {
    let name: String
    @ViewBuilder let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name.uppercased())
                .font(.system(size: 11))
                .tracking(0.3)
                .foregroundStyle(.secondary)
            value
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension StatCell where Value == Text {
    init(_ name: String, _ text: String) {
        self.init(name: name) { Text(text) }
    }
}

/// A heart rate with a pink heart, or a dash when there is none.
struct HeartRateText: View {
    let bpm: Int?

    var body: some View {
        if let bpm {
            HStack(spacing: 4) {
                Text("♥").foregroundStyle(.pink)
                Text("\(bpm)")
            }
        } else {
            Text("—")
        }
    }
}

/// A Copy button that copies `text` and briefly reads "Copied".
struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy") {
            Clipboard.copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .help("Copy \(text) to the clipboard")
    }
}

/// A small green "In progress" label for the walk that hasn't ended yet.
struct InProgressBadge: View {
    var body: some View {
        Text("In progress")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.green)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(.green.opacity(0.15)))
    }
}
