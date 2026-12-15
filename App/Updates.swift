import Foundation
import Observation
import Sparkle

/// Finds newer versions of Strider on GitHub and installs them, using Sparkle.
///
/// Sparkle checks once a day on its own. Strider has no Dock icon, so Sparkle's window for a new version would
/// usually open behind whatever app is in front. Instead, Strider keeps the version in `waitingVersion` and shows a
/// reminder: a dot on the menu bar figure, a line in the panel and an Install item in the right-click menu.
/// Any of them brings Sparkle's window to the front. It reads the list of
/// versions from the address in the `SUFeedURL` Info.plist key, which only `scripts/make-dmg.sh` fills in.
/// So a copy built in Xcode never offers to replace itself with a release, and neither do unit tests or
/// simulated runs, which pass no address at all.
@MainActor @Observable final class Updates: NSObject {
    /// Whether this copy of the app can update itself.
    let isAvailable: Bool

    /// Whether a check can start now. False while one is already running, and always false when updates aren't available.
    private(set) var canCheckNow = false

    /// The new version the daily check found and the owner hasn't looked at yet, like "1.2". Nil the rest of the time.
    private(set) var waitingVersion: String?

    /// Whether Sparkle looks for new versions once a day on its own. Saved by Sparkle, not in `AppSettings`.
    ///
    /// Only a real change is passed on. Sparkle saves whatever it's given, so copying its own value back at launch
    /// would pin the Info.plist default in the owner's settings for good.
    var checksAutomatically: Bool {
        didSet {
            guard let updater = controller?.updater, updater.automaticallyChecksForUpdates != checksAutomatically else { return }
            updater.automaticallyChecksForUpdates = checksAutomatically
        }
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
    ///
    /// When the daily check has already found one, this brings its window to the front instead.
    func checkNow() {
        controller?.checkForUpdates(nil)
    }

    /// Starts the reminder for a version the daily check found.
    func reminderNeeded(for version: String) {
        waitingVersion = version
    }

    /// Ends the reminder, once the owner has seen the update window or the update is over.
    func reminderDone() {
        waitingVersion = nil
    }

    /// The right-click menu's update item: an Install item while a new version is waiting, otherwise Check for Updates….
    nonisolated static func menuTitle(waitingVersion: String?) -> String {
        waitingVersion.map { "Install Strider \($0)…" } ?? "Check for Updates…"
    }

    /// The panel's line while a new version is waiting.
    nonisolated static func panelText(version: String) -> String {
        "Strider \(version) is ready to install."
    }

    /// The version line for Settings, like "Version 1.2 (build 140)".
    nonisolated static func versionText(_ info: [String: Any]?) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        guard let build = info?["CFBundleVersion"] as? String else { return "Version \(version)" }
        return "Version \(version) (build \(build))"
    }

    /// The line under the version in Settings, saying how this copy gets new versions.
    var settingsDetail: String { Self.settingsDetail(isAvailable: isAvailable) }

    nonisolated static func settingsDetail(isAvailable: Bool) -> String {
        isAvailable
            ? "Strider installs new versions from GitHub when you say yes."
            : "This copy was built on this Mac, so it doesn't update itself."
    }
}

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    /// Tells Sparkle that Strider shows its own reminder for a new version found by the daily check.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Lets Sparkle show its window only when it can bring it to the front: just after launch, or when the Mac has been
    /// idle. Otherwise the window would sit unseen behind other apps, so Strider shows its reminder instead.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate {
            reminderNeeded(for: update.displayVersionString)
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        reminderDone()
    }

    func standardUserDriverWillFinishUpdateSession() {
        reminderDone()
    }
}
