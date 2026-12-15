import AppKit
import SwiftUI
import TreadmillCore

/// What sits in the menu bar: the walking figure, plus the speed and distance while a walk is in progress.
/// The figure has a small dot while a new version of Strider is waiting to be installed.
struct MenuBarLabel: View {
    let state: AppState
    let settings: AppSettings
    let mainWindow: MainWindowModel
    let updates: Updates
    @Environment(\.openWindow) private var openWindow

    /// The walking figure, with a red dot while a new version is waiting.
    private var figure: Image {
        updates.waitingVersion == nil ? Image(systemName: "figure.walk") : Image(nsImage: Self.figureWithDot)
    }

    var body: some View {
        Group {
            if state.beltState == .idle {
                figure
            } else {
                HStack(spacing: 4) {
                    figure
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

    /// The walking figure with a red dot just past its top right, like a badge.
    ///
    /// The menu bar shows only the first image in the label, so the figure and dot are drawn as one image. It can't be a
    /// template image, which the menu bar paints in one colour, or the dot would lose its red. So the figure is
    /// painted here in the text colour for the menu bar's current look, which the drawing picks up each time it's shown.
    /// A clear ring around the dot keeps it from running into the figure's head.
    static let figureWithDot: NSImage = {
        let figure = NSImage(systemSymbolName: "figure.walk", accessibilityDescription: nil)!
            .withSymbolConfiguration(NSImage.SymbolConfiguration(textStyle: .body))!
        let dot: CGFloat = 5
        let ring: CGFloat = 1.5
        let size = NSSize(width: figure.size.width + dot, height: figure.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let figureRect = NSRect(origin: .zero, size: figure.size)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            figure.draw(in: figureRect)
            NSColor.labelColor.set()
            figureRect.fill(using: .sourceIn)
            context.endTransparencyLayer()

            let dotRect = NSRect(x: size.width - dot, y: size.height - dot, width: dot, height: dot)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dotRect.insetBy(dx: -ring, dy: -ring)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Strider, new version ready"
        return image
    }()
}
