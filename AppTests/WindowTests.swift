import AppKit
import Foundation
import Testing
import TreadmillCore
@testable import TreadmillController

@Test @MainActor func copyPutsJustTheDistanceOnTheClipboard() {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("TreadmillControllerTests.copy"))
    defer { pasteboard.releaseGlobally() }
    Clipboard.copy(WalkFormat.copyText(distanceMeters: 130, units: .imperial), to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "0.08")
}

@Test func savedSamplesTurnBackIntoWalkSamples() {
    let sample = WalkSample(at: Date(timeIntervalSince1970: 5), speedHundredthsKmh: 400, distanceMeters: 30,
                            treadmillSteps: 50, heartRate: 98, cadence: 49)
    #expect(WalkSampleRecord(sample).sample == sample)
}

@Test @MainActor func mainWindowStartsOnNow() {
    #expect(MainWindowModel().tab == .now)
}

@Test @MainActor func showNowTurnsTheWindowBackToNow() {
    let model = MainWindowModel()
    model.tab = .settings
    model.showNow()
    #expect(model.tab == .now)
}
