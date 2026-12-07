import os
import ServiceManagement

/// Something that can make this app open when the owner logs in. Tests use a fake.
@MainActor protocol LoginItemService {
    /// Whether the app is already set to open at login, or waiting for the owner to approve that.
    var isRegistered: Bool { get }
    func register() throws
    func unregister() throws
}

/// The real login item: this app, through `SMAppService.mainApp`.
struct MainAppLoginItem: LoginItemService {
    var isRegistered: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

/// Keeps the app's login item in step with the "Launch at login" setting.
@MainActor final class LaunchAtLogin {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TreadmillController", category: "login")

    private let settings: AppSettings
    private let service: LoginItemService?

    /// - Parameter service: The login item to change, or nil to change nothing.
    ///   The app passes nil while hosting unit tests or simulating, so those runs never touch
    ///   the owner's real login items.
    init(settings: AppSettings, service: LoginItemService?) {
        self.settings = settings
        self.service = service
    }

    /// Whether the toggle can really change the login item. False while hosting unit tests or simulating.
    var canChange: Bool { service != nil }

    /// Called once when the app starts.
    ///
    /// On the first real launch, it adds the login item if the setting is on. After that it never
    /// adds it by itself: the setting follows the real login item, so removing the app in
    /// System Settings > Login Items sticks.
    func setUpAtLaunch() {
        guard let service else { return }
        if !settings.loginItemSetUp {
            settings.loginItemSetUp = true
            if settings.launchAtLogin, !service.isRegistered {
                do {
                    try service.register()
                } catch {
                    Self.log.error("Could not add the login item: \(error)")
                }
            }
        }
        refresh()
    }

    /// Makes the setting match the real login item, which the owner may have changed in System Settings.
    func refresh() {
        guard let service else { return }
        settings.launchAtLogin = service.isRegistered
    }

    /// Turns the setting on or off and adds or removes the login item to match.
    ///
    /// If the login item can't be changed, the setting goes back to match what the login item really is.
    /// Without a login item to change, this does nothing, so the toggle never claims a change that didn't happen.
    func set(_ on: Bool) {
        guard let service else { return }
        settings.launchAtLogin = on
        do {
            if on {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            Self.log.error("Could not \(on ? "add" : "remove") the login item: \(error)")
            settings.launchAtLogin = service.isRegistered
        }
    }
}
