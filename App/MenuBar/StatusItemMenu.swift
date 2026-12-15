import AppKit

/// The menu that appears when the owner right-clicks the menu bar item: open the main window on Now,
/// History or Settings, check for a new version, or quit.
///
/// SwiftUI's menu bar item only knows about left clicks, so this watches the app's own right clicks and
/// picks out the ones that land on the menu bar item.
@MainActor final class StatusItemMenu: NSObject {
    private let mainWindow: MainWindowModel
    private let updates: Updates
    private var monitor: Any?

    init(mainWindow: MainWindowModel, updates: Updates) {
        self.mainWindow = mainWindow
        self.updates = updates
    }

    /// Starts watching for right clicks on the menu bar item. Calling it again does nothing.
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            // AppKit calls this on the main thread, but its type doesn't say so.
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { self?.showMenu(for: event) ?? false }
            return handled ? nil : event
        }
    }

    /// Shows the menu when the click landed on the menu bar item, and says whether it did.
    private func showMenu(for event: NSEvent) -> Bool {
        guard let window = event.window, Self.isMenuBarItem(window), let view = window.contentView else { return false }
        NSMenu.popUpContextMenu(makeMenu(), with: event, for: view)
        return true
    }

    /// The right-click menu: the main window's three views, Check for Updates… (or Install, when a new version is waiting), then Quit.
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        // Items are enabled or not as set here, rather than by AppKit asking each target.
        menu.autoenablesItems = false
        menu.addItem(item("Now", tab: .now))
        menu.addItem(item("History", tab: .history))
        menu.addItem(item("Settings…", tab: .settings))
        menu.addItem(.separator())
        let check = NSMenuItem(title: Updates.menuTitle(waitingVersion: updates.waitingVersion),
                               action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        check.isEnabled = updates.canCheckNow
        menu.addItem(check)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Strider",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    private func item(_ title: String, tab: MainTab) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(open(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = tab
        return item
    }

    @objc private func checkForUpdates() {
        updates.checkNow()
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let tab = sender.representedObject as? MainTab else { return }
        mainWindow.show(tab)
    }

    private static func isMenuBarItem(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("StatusBarWindow")
    }
}
