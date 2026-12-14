import Foundation
import Observation
import Sparkle

/// Finds newer versions of Strider on GitHub and installs them, using Sparkle.
///
/// Sparkle checks once a day on its own and shows a window when there's a new version. It reads the list of
/// versions from the address in the `SUFeedURL` Info.plist key, which only `scripts/make-dmg.sh` fills in.
/// So a copy built in Xcode never offers to replace itself with a release, and neither do unit tests or
/// simulated runs, which pass no address at all.
@MainActor @Observable final class Updates: NSObject {
    /// Whether this copy of the app can update itself.
    let isAvailable: Bool

    /// Whether a check can start now. False while one is already running, and always false when updates aren't available.
    private(set) var canCheckNow = false

    /// Whether Sparkle looks for new versions once a day on its own. Saved by Sparkle, not in `AppSettings`.
    var checksAutomatically: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// - Parameter feedURL: Where the list of versions lives, or nil or empty to leave the updater off.
    init(feedURL: String?) {
        isAvailable = !(feedURL ?? "").isEmpty
        checksAutomatically = false
        super.init()
        guard isAvailable else { return }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            // Sparkle changes this on the main thread, but KVO's type doesn't say so.
            nonisolated(unsafe) let updater = updater
            MainActor.assumeIsolated { self?.canCheckNow = updater.canCheckForUpdates }
        }
    }

    /// The feed address from this copy's Info.plist, empty when it was built without one.
    static var bundledFeedURL: String? {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    /// Looks for a new version now and shows the result, even when there's nothing new.
    func checkNow() {
        controller?.checkForUpdates(nil)
    }

    /// The version line for Settings, like "Version 1.2 (build 140)".
    nonisolated static func versionText(_ info: [String: Any]?) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        guard let build = info?["CFBundleVersion"] as? String else { return "Version \(version)" }
        return "Version \(version) (build \(build))"
    }

    /// The line under the version in Settings, saying how this copy gets new versions.
    var settingsDetail: String {
        isAvailable
            ? "Strider installs new versions from GitHub when you say yes."
            : "This copy was built on this Mac, so it doesn't update itself."
    }
}

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    /// Tells Sparkle that this menu bar app knows its update window may not come to the front by itself.
    ///
    /// Strider has no Dock icon, so Sparkle shows the window for a daily check without taking focus from whatever
    /// the owner is typing into. Without this, Sparkle logs a warning at every launch.
    var supportsGentleScheduledUpdateReminders: Bool { true }
}
