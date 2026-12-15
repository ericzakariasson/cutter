import AppKit
import ApplicationServices

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var settings: SettingsWindowController?
    private var statusMenu: StatusMenuController?
    private var menuBarCleanup: MenuBarCleanupController?
    private let menuBarDropdown = MenuBarDropdownController()
    private var screenObserver: NSObjectProtocol?
    private var terminationSignal: DispatchSourceSignal?
    private let screenshots = ScreenshotPanelController()
    private var emojiBar: EmojiBarController?
    private let screenRegions = ScreenRegionActions()
    private var clipboard: ClipboardPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAnotherInstanceRunning() {
            NSLog(
                "Cutter %@: already running, quitting this copy. Accessibility access: %@.",
                AppInfo.version,
                AXIsProcessTrusted() ? "allowed" : "not allowed yet"
            )
            NSApp.terminate(nil)
            return
        }

        NSApp.mainMenu = makeMainMenu()

        let model = AppModel()
        let settings = SettingsWindowController(model: model)
        model.showSettings = { [weak settings] in
            settings?.show(activating: true)
        }
        model.toggleRecentScreenshots = { [screenshots] in
            screenshots.toggle()
        }
        screenRegions.environment.markUp = { [screenshots] file in
            screenshots.markUp(file)
        }
        model.copyTextFromScreenRegion = { [screenRegions] in
            screenRegions.copyTextFromScreenRegion()
        }
        model.captureAndMarkUp = { [screenRegions] in
            screenRegions.captureAndMarkUp()
        }
        // From here on Cutter remembers what is copied, in memory, for as long as it runs.
        let recorder = ClipboardRecorder(pasteboard: .general)
        let clipboard = ClipboardPanelController(recorder: recorder)
        recorder.start()
        self.clipboard = clipboard
        model.toggleClipboardHistory = { [clipboard] in
            clipboard.toggle()
        }
        let emojiBar = EmojiBarController(inserter: EmojiInserter(recorder: recorder))
        emojiBar.prewarm()
        self.emojiBar = emojiBar
        model.showEmojiAndSymbols = { [emojiBar] in
            emojiBar.toggle()
        }
        let statusMenu = StatusMenuController(model: model) { [weak settings] in
            settings?.show(activating: true)
        }
        if model.menuBar.isEnabled {
            // Before the icon goes in: macOS reads an item's place when it is put in.
            MenuBarCleanupController.seedPlaces(in: UserDefaults.standard)
        }
        statusMenu.install()
        startMenuBarCleanup(model: model, statusMenu: statusMenu, settings: settings)
        self.model = model
        self.settings = settings
        self.statusMenu = statusMenu

        NSLog(
            "Cutter %@ started. Accessibility access: %@.",
            AppInfo.version,
            model.permission.isTrusted ? "allowed" : "not allowed yet"
        )
        // The menu bar lays the icon out a moment after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak statusMenu] in
            NSLog("Cutter: menu bar icon %@", statusMenu?.placementDescription ?? "not shown")
        }

        if !model.permission.isTrusted {
            // First run: explain the permission. Do not grab keyboard focus; the user did
            // not necessarily launch Cutter by hand (login item).
            settings.show(activating: false)
        }
    }

    /// Cutter's dividers go into the menu bar after its icon, so that they land left of
    /// it, and the icons left of them are hidden once macOS has laid everything out.
    private func startMenuBarCleanup(model: AppModel, statusMenu: StatusMenuController, settings: SettingsWindowController) {
        var environment = MenuBarCleanupController.Environment()
        environment.anchorFrame = { [weak statusMenu] in statusMenu?.iconFrame }
        environment.removeAnchor = { [weak statusMenu] in statusMenu?.remove() }
        environment.installAnchor = { [weak statusMenu] in statusMenu?.install() }
        environment.isDropdownOpen = { [menuBarDropdown] in menuBarDropdown.isOpen }
        environment.isSettingsOpen = { [weak settings] in settings?.isOpen ?? false }
        environment.notice = { [weak model] notice in model?.menuBarNotice = notice }
        let cleanup = MenuBarCleanupController(configuration: model.menuBar, environment: environment)
        menuBarCleanup = cleanup

        model.toggleHiddenMenuBarIcons = { [cleanup] in cleanup.toggle() }
        // The list of hidden icons under Cutter's icon.
        menuBarDropdown.anchorFrame = { [weak statusMenu] in statusMenu?.iconFrame }
        menuBarDropdown.model.environment.hidden = { [cleanup] in cleanup.hiddenExtras(in: $0) }
        menuBarDropdown.model.environment.isShownInMenuBar = { [cleanup] in
            cleanup.state == .expanded || cleanup.state == .expandedAll
        }
        menuBarDropdown.model.environment.open = { [cleanup] in cleanup.open($0) }
        menuBarDropdown.model.environment.toggleInMenuBar = { [cleanup] in cleanup.toggle() }
        model.toggleMenuBarDropdown = { [menuBarDropdown] in menuBarDropdown.toggle() }
        model.showAllMenuBarIcons = { [cleanup] in cleanup.revealAll() }
        model.resetMenuBarDividers = { [cleanup] in cleanup.resetDividerPositions() }
        model.menuOpenDidChange = { [cleanup] isOpen in cleanup.isMenuOpen = isOpen }
        model.menuBarDidChange = { [cleanup, menuBarDropdown, weak statusMenu] configuration in
            if !configuration.isEnabled {
                menuBarDropdown.close(.command)
            }
            cleanup.apply(configuration)
            statusMenu?.updateClickRouting()
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [cleanup] _ in
            cleanup.screensChanged()
        }
        cleanup.start()

        // `kill` ends an app without telling it. Asked this way, Cutter quits as it
        // does from its menu, and makes its dividers short before it goes.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        terminationSignal = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBarCleanup?.prepareForTermination()
    }

    /// Opening Cutter again while it runs (Finder, Spotlight, `open`) shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings?.show(activating: true)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func showSettings() {
        settings?.show(activating: true)
    }

    private func isAnotherInstanceRunning() -> Bool {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return false
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains { $0.processIdentifier != ownPID }
    }

    /// A menu bar app shows no main menu, but without one the settings window would not
    /// respond to ⌘W, ⌘M, ⌘, or ⌘Q.
    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Cutter", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Cutter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(withTitle: "Cutter", action: nil, keyEquivalent: "").submenu = appMenu

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        mainMenu.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windowMenu

        return mainMenu
    }
}
