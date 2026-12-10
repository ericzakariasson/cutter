import AppKit
import CutterCore

/// The menu bar item: every action, with its shortcut, plus Settings and Quit.
///
/// While Cutter tidies the menu bar, a click on its icon opens the list of the hidden
/// icons, and the menu is on the right button, or the left one with Control. With the
/// tidying off, every click opens the menu.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let showSettings: () -> Void
    private let screenCount: () -> Int
    private let currentEvent: () -> NSEvent?
    private let defaults: MenuBarItemDefaults
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    /// - Parameter currentEvent: the event being handled when a menu item's action runs.
    init(
        model: AppModel,
        screenCount: @escaping () -> Int = { NSScreen.screens.count },
        currentEvent: @escaping () -> NSEvent? = { NSApp.currentEvent },
        defaults: MenuBarItemDefaults = UserDefaults.standard,
        showSettings: @escaping () -> Void
    ) {
        self.model = model
        self.screenCount = screenCount
        self.currentEvent = currentEvent
        self.defaults = defaults
        self.showSettings = showSettings
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Puts the icon in the menu bar.
    func install() {
        defaults.prepare(.main)
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A name of its own: Cutter can have dividers in the menu bar as well, and
        // macOS keeps the place of each item under its name.
        statusItem.autosaveName = MenuBarItem.main.autosaveName
        statusItem.isVisible = true
        self.statusItem = statusItem

        statusItem.button?.image = MenuBarIcon.makeImage()
        updateClickRouting()
    }

    /// Takes the icon out of the menu bar. Its place in Cutter's settings is not kept
    /// by macOS then; whoever puts it in again gives it one first.
    func remove() {
        guard let statusItem else {
            return
        }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    /// Where the icon is on screen, or nil while macOS has not laid it out.
    var iconFrame: CGRect? {
        statusItem?.button?.window?.frame
    }

    /// Sets what a click on the icon does, by whether the menu bar is being tidied.
    func updateClickRouting() {
        guard let statusItem, let button = statusItem.button else {
            return
        }
        if model.menuBar.isEnabled {
            // No menu of its own: the clicks come here, and the menu is opened for
            // the ones that ask for it.
            statusItem.menu = nil
            button.target = self
            button.action = #selector(iconClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        } else {
            button.target = nil
            button.action = nil
            statusItem.menu = menu
        }
    }

    /// What a click on the icon means, from the event that made it.
    static func click(for event: NSEvent?, configuration: MenuBarCleanupConfiguration) -> MenuBarIconClick {
        let type = event?.type
        let flags = event?.modifierFlags ?? []
        return MenuBarIconClick.route(
            isSecondaryButton: type == .rightMouseUp || type == .rightMouseDown,
            control: flags.contains(.control),
            option: flags.contains(.option),
            cleanupEnabled: configuration.isEnabled,
            alwaysHiddenEnabled: configuration.alwaysHiddenEnabled
        )
    }

    @objc private func iconClicked(_ sender: Any?) {
        perform(Self.click(for: currentEvent(), configuration: model.menuBar))
    }

    func perform(_ click: MenuBarIconClick) {
        switch click {
        case .openDropdown:
            model.toggleMenuBarDropdown?()
        case .revealAll:
            model.showAllMenuBarIcons?()
        case .openMenu:
            openMenu()
        }
    }

    /// Opens the menu under the icon, as a status item with a menu does by itself.
    private func openMenu() {
        guard let statusItem else {
            return
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// For the log: where the icon sits, or that macOS is not showing it.
    var placementDescription: String {
        guard let statusItem, statusItem.isVisible, let frame = statusItem.button?.window?.frame else {
            return "not shown"
        }
        return "shown at x \(Int(frame.minX))"
    }

    func menuWillOpen(_ menu: NSMenu) {
        model.menuDidOpen()
    }

    func menuDidClose(_ menu: NSMenu) {
        model.menuDidClose()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let isTrusted = model.permission.isTrusted

        if !isTrusted {
            menu.addItem(makeItem("Allow Accessibility Access…", action: #selector(openSettings)))
            menu.addItem(.separator())
        }

        for action in WindowAction.allCases {
            if action == .previousDisplay || action == .toggleFullScreen || action == .recentScreenshots || action == .ocrScreenRegion
                || action == .toggleHiddenMenuBarIcons {
                menu.addItem(.separator())
            }
            let item = makeItem(action.title, action: #selector(performAction(_:)))
            item.representedObject = action.rawValue
            item.image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil)
            item.isEnabled = (isTrusted || !action.needsAccessibility)
                && (!action.movesBetweenDisplays || screenCount() > 1)
                && (action != .toggleHiddenMenuBarIcons || model.menuBar.isEnabled)
            if let combo = model.configuration.shortcut(for: action),
               let keyEquivalent = KeyComboFormatter.menuKeyEquivalent(for: combo.keyCode) {
                item.keyEquivalent = keyEquivalent
                item.keyEquivalentModifierMask = combo.modifiers.eventFlags
            }
            menu.addItem(item)
        }
        if model.menuBar.isEnabled, model.menuBar.alwaysHiddenEnabled {
            let showAll = makeItem("Show All Menu Bar Icons", action: #selector(showAllMenuBarIcons))
            showAll.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: nil)
            menu.addItem(showAll)
        }

        menu.addItem(.separator())
        let settings = makeItem("Settings…", action: #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit Cutter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func makeItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let action = WindowAction(rawValue: rawValue)
        else {
            return
        }
        if let event = currentEvent(), let combo = model.configuration.shortcut(for: action),
           Self.isShortcutOnAnotherKey(event, for: combo) {
            return
        }
        model.perform(action)
    }

    /// A menu key equivalent is a character, so an item also fires for another key that
    /// types the same one: the main 1 for a shortcut on the keypad's 1. That press is not
    /// the shortcut. Choosing the item with the mouse, or with the arrow keys and Return,
    /// is something else and always runs it.
    static func isShortcutOnAnotherKey(_ event: NSEvent, for combo: KeyCombo) -> Bool {
        guard event.type == .keyDown, event.keyCode != combo.keyCode else {
            return false
        }
        return KeyCombo.Modifiers(event.modifierFlags) == combo.modifiers
            && KeyComboFormatter.menuKeyEquivalent(for: event.keyCode) == KeyComboFormatter.menuKeyEquivalent(for: combo.keyCode)
    }

    @objc private func openSettings() {
        showSettings()
    }

    @objc private func showAllMenuBarIcons() {
        model.showAllMenuBarIcons?()
    }
}
