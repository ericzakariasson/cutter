import AppKit
import Combine
import CutterCore

/// Registers system-wide shortcuts. `HotKeyCenter` is the real one.
protocol HotKeyRegistering: AnyObject {
    var onHotKey: ((WindowAction) -> Void)? { get set }

    /// Replaces every registration. Returns the status for each shortcut macOS rejected.
    func register(_ assignments: [(action: WindowAction, combo: KeyCombo)]) -> [WindowAction: OSStatus]
    func unregisterAll()
}

/// The app's state: the shortcut configuration and whether its shortcuts are live.
final class AppModel: ObservableObject {
    @Published private(set) var configuration: ShortcutConfiguration
    /// Actions whose shortcut macOS rejected, with the status it gave.
    @Published private(set) var failedRegistrations: [WindowAction: OSStatus] = [:]
    /// A one-line note about the last change, shown under the shortcut list.
    @Published private(set) var notice: String?
    /// How the menu bar is tidied.
    @Published private(set) var menuBar: MenuBarCleanupConfiguration
    /// A line about the divider when it cannot hide anything, shown with the settings.
    @Published var menuBarNotice: String?

    let permission: AccessibilityPermission
    let recorder = ShortcutRecorder()
    let loginItem = LoginItem()

    /// Set by the app delegate; called when a shortcut needs the user's attention.
    var showSettings: (() -> Void)?
    /// Set by the app delegate; shows or hides the recent-screenshots panel.
    var toggleRecentScreenshots: (() -> Void)?
    /// Set by the app delegate; shows or hides Cutter's semantic emoji search bar.
    var showEmojiAndSymbols: (() -> Void)?
    /// Set by the app delegate; shows or hides the clipboard history.
    var toggleClipboardHistory: (() -> Void)?
    /// Set by the app delegate; lets the user select a part of the screen and copies
    /// the text in it.
    var copyTextFromScreenRegion: (() -> Void)?
    /// Set by the app delegate; captures a part of the screen and opens it in Markup.
    var captureAndMarkUp: (() -> Void)?
    /// Set by the app delegate; shows the hidden menu bar icons, or hides them again.
    var toggleHiddenMenuBarIcons: (() -> Void)?
    /// Set by the app delegate; opens the list of the hidden menu bar icons, or closes it.
    var toggleMenuBarDropdown: (() -> Void)?
    /// Set by the app delegate; shows the always-hidden menu bar icons as well.
    var showAllMenuBarIcons: (() -> Void)?
    /// Set by the app delegate; puts the dividers back beside Cutter's icon.
    var resetMenuBarDividers: (() -> Void)?
    /// Set by the app delegate; called when the menu bar settings have changed.
    var menuBarDidChange: ((MenuBarCleanupConfiguration) -> Void)?
    /// Set by the app delegate; called when Cutter's menu opens and closes.
    var menuOpenDidChange: ((Bool) -> Void)?

    private let store: ShortcutStore
    private let menuBarStore: MenuBarCleanupStore
    private let hotKeys: HotKeyRegistering
    private let act: (WindowAction) throws -> Void
    private let menuAnswersTo: (KeyCombo) -> Bool
    private var isMenuOpen = false
    private var cancellables: Set<AnyCancellable> = []

    /// - Parameters:
    ///   - act: what carries out an action. The default acts on the focused window; tests
    ///     pass their own so that they can never move anyone's windows.
    ///   - menuAnswersTo: whether the open menu runs a shortcut's item by itself.
    init(
        store: ShortcutStore = ShortcutStore(),
        menuBarStore: MenuBarCleanupStore = MenuBarCleanupStore(),
        permission: AccessibilityPermission = AccessibilityPermission(),
        hotKeys: HotKeyRegistering = HotKeyCenter(),
        act: ((WindowAction) throws -> Void)? = nil,
        menuAnswersTo: @escaping (KeyCombo) -> Bool = KeyComboFormatter.menuAnswers(to:)
    ) {
        self.store = store
        self.menuBarStore = menuBarStore
        self.menuBar = menuBarStore.load()
        self.permission = permission
        self.hotKeys = hotKeys
        self.menuAnswersTo = menuAnswersTo
        self.configuration = store.load()
        if let act {
            self.act = act
        } else {
            let windows = WindowManager()
            self.act = { try windows.perform($0) }
        }

        hotKeys.onHotKey = { [weak self] action in
            self?.perform(action)
        }

        permission.$isTrusted
            .combineLatest(recorder.$recordingAction)
            .sink { [weak self] isTrusted, recordingAction in
                self?.syncHotKeys(isTrusted: isTrusted, isRecording: recordingAction != nil)
            }
            .store(in: &cancellables)
    }

    func perform(_ action: WindowAction) {
        if action.behavior == .showRecentScreenshots {
            toggleRecentScreenshots?()
            return
        }
        if action.behavior == .showEmojiAndSymbols {
            showEmojiAndSymbols?()
            return
        }
        if action.behavior == .showClipboardHistory {
            toggleClipboardHistory?()
            return
        }
        if action.behavior == .copyTextFromScreenRegion {
            copyTextFromScreenRegion?()
            return
        }
        if action.behavior == .captureAndMarkUp {
            captureAndMarkUp?()
            return
        }
        if action.behavior == .toggleHiddenMenuBarIcons {
            toggleHiddenMenuBarIcons?()
            return
        }
        do {
            try act(action)
        } catch WindowManagerError.accessibilityNotGranted {
            permission.refresh()
            showSettings?()
        } catch {
            NSLog("Cutter: %@ did nothing: %@", action.title, String(describing: error))
            NSSound.beep()
        }
    }

    func setShortcut(_ combo: KeyCombo?, for action: WindowAction) {
        let displaced = configuration.setShortcut(combo, for: action)
        if let combo, let displaced {
            notice = "\(KeyComboFormatter.string(for: combo)) now triggers \(action.title) instead of \(displaced.title)."
        } else {
            notice = nil
        }
        configurationDidChange()
    }

    func resetToDefaults() {
        configuration.resetToDefaults()
        notice = nil
        configurationDidChange()
    }

    /// Changes how the menu bar is tidied, saves it, and tells whoever does the tidying.
    func setMenuBar(_ configuration: MenuBarCleanupConfiguration) {
        guard configuration != menuBar else {
            return
        }
        menuBar = configuration
        menuBarStore.save(configuration)
        menuBarDidChange?(configuration)
    }

    /// While Cutter's menu is open, its items answer to the same keys as the global
    /// shortcuts. The global ones step aside so that one key press runs an action once.
    /// A shortcut the menu does not answer to stays registered, so it keeps working.
    func menuDidOpen() {
        isMenuOpen = true
        syncHotKeys()
        menuOpenDidChange?(true)
    }

    func menuDidClose() {
        isMenuOpen = false
        syncHotKeys()
        menuOpenDidChange?(false)
    }

    private func configurationDidChange() {
        store.save(configuration)
        syncHotKeys()
    }

    private func syncHotKeys() {
        syncHotKeys(isTrusted: permission.isTrusted, isRecording: recorder.recordingAction != nil)
    }

    /// Shortcuts are live only while Cutter can act on them: without Accessibility access
    /// a registered window shortcut would swallow the key press and do nothing. Showing
    /// the screenshots needs no such access and stays live. All shortcuts pause while one
    /// is being recorded, so the recorder sees the keys, and while the menu is open.
    private func syncHotKeys(isTrusted: Bool, isRecording: Bool) {
        guard !isRecording else {
            hotKeys.unregisterAll()
            return
        }
        let assignments = configuration.assignments.filter { isTrusted || !$0.action.needsAccessibility }
        guard !isMenuOpen else {
            _ = hotKeys.register(assignments.filter { !menuAnswersTo($0.combo) })
            return
        }

        let failures = hotKeys.register(assignments)
        failedRegistrations = failures

        let registered = assignments
            .filter { failures[$0.action] == nil }
            .map { "\($0.action.title) \(KeyComboFormatter.string(for: $0.combo))" }
        var summary = isTrusted ? "" : "window shortcuts off: Accessibility access not granted; "
        summary += "registered \(registered.count) shortcuts: \(registered.joined(separator: ", "))"
        for (action, status) in failures.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            summary += "; macOS rejected the shortcut for \(action.title) (status \(status))"
        }
        log(summary)
    }

    private var lastLogLine: String?

    /// Logs shortcut state changes. Pausing and resuming with nothing changed logs nothing.
    private func log(_ line: String) {
        guard line != lastLogLine else {
            return
        }
        lastLogLine = line
        NSLog("Cutter: %@", line)
    }
}
