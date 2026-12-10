import AppKit
import Carbon.HIToolbox
import Testing

@testable import Cutter
import CutterCore

/// Stands in for the real hot key registration, so the tests never take a key away from
/// whoever is using this Mac. It records what would be registered.
private final class FakeHotKeys: HotKeyRegistering {
    var onHotKey: ((WindowAction) -> Void)?
    var rejecting: [WindowAction: OSStatus] = [:]
    private(set) var registered: [WindowAction: KeyCombo] = [:]

    func register(_ assignments: [(action: WindowAction, combo: KeyCombo)]) -> [WindowAction: OSStatus] {
        registered = [:]
        var failures: [WindowAction: OSStatus] = [:]
        for (action, combo) in assignments {
            if let status = rejecting[action] {
                failures[action] = status
            } else {
                registered[action] = combo
            }
        }
        return failures
    }

    func unregisterAll() {
        registered = [:]
    }
}

/// A model that keeps its settings in memory, registers nothing with macOS, and hands
/// actions to `act` instead of moving a window.
@MainActor
private func makeModel(
    storage: InMemoryShortcutStorage = InMemoryShortcutStorage(),
    hotKeys: FakeHotKeys = FakeHotKeys(),
    act: @escaping (WindowAction) throws -> Void = { _ in },
    isTrusted: @escaping () -> Bool = { true }
) -> AppModel {
    AppModel(
        store: ShortcutStore(storage: storage),
        permission: AccessibilityPermission(check: isTrusted),
        hotKeys: hotKeys,
        act: act
    )
}

private func keyEvent(_ type: NSEvent.EventType, _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(
        with: type,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false,
        keyCode: keyCode
    )!
}

private func keyDown(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    keyEvent(.keyDown, keyCode, modifiers)
}

// Key positions on a US keyboard.
private let keyA: UInt16 = 0
private let keyC: UInt16 = 8
private let keyQ: UInt16 = 12
private let keyT: UInt16 = 17
private let usLayout: [UInt16: String] = [keyA: "a", keyC: "c", keyQ: "q", keyT: "t"]

private let controlOption: KeyCombo.Modifiers = [.control, .option]
/// The modifiers of every default shortcut.
private let controlCommand = ShortcutConfiguration.defaultModifiers
private let defaultCount = ShortcutConfiguration.defaultShortcuts.count
/// What stays registered without Accessibility access: the two actions that move no window.
private let screenshotsShortcutOnly: [WindowAction: KeyCombo] = [
    .recentScreenshots: KeyCombo(keyCode: KeyCode.s, modifiers: controlCommand),
    .emojiAndSymbols: KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand),
    .clipboardHistory: KeyCombo(keyCode: KeyCode.v, modifiers: controlCommand),
]
private let controlCommandReturn = KeyCombo(keyCode: KeyCode.returnKey, modifiers: controlCommand)

@MainActor
@Suite struct ShortcutRecorderTests {
    private func makeRecorder(layout: [UInt16: String] = usLayout) -> ShortcutRecorder {
        let recorder = ShortcutRecorder()
        recorder.onRejectedKey = {}
        recorder.characterForKeyCode = { layout[$0] }
        return recorder
    }

    @Test func recordsAKeyWithModifiers() {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .topHalf) { committed.append($0) }
        #expect(recorder.recordingAction == .topHalf)

        let passedOn = recorder.handle(keyDown(keyT, [.control, .option]))
        #expect(passedOn == nil)
        #expect(committed == [KeyCombo(keyCode: keyT, modifiers: controlOption)])
        #expect(recorder.recordingAction == nil)
        #expect(recorder.warning == nil)
    }

    @Test func rejectsAKeyWithoutARealModifierAndKeepsRecording() {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        var rejections = 0
        recorder.onRejectedKey = { rejections += 1 }
        recorder.toggle(for: .topHalf) { committed.append($0) }

        #expect(recorder.handle(keyDown(keyT)) == nil)
        #expect(recorder.handle(keyDown(keyT, [.shift])) == nil)
        #expect(committed.isEmpty)
        #expect(rejections == 2)
        #expect(recorder.recordingAction == .topHalf)
        #expect(recorder.hint != nil)
        recorder.cancel()
    }

    @Test func escapeCancelsAndDeleteClears() {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []

        recorder.toggle(for: .maximize) { committed.append($0) }
        #expect(recorder.handle(keyDown(KeyCode.escape)) == nil)
        #expect(recorder.recordingAction == nil)
        #expect(committed.isEmpty)

        recorder.toggle(for: .maximize) { committed.append($0) }
        #expect(recorder.handle(keyDown(KeyCode.delete)) == nil)
        #expect(recorder.recordingAction == nil)
        #expect(committed.count == 1)
        #expect(committed.first == .some(nil))
    }

    @Test func clickingTheSameFieldAgainStopsRecordingAndAnotherFieldTakesOver() {
        let recorder = makeRecorder()
        recorder.toggle(for: .maximize) { _ in }
        recorder.toggle(for: .maximize) { _ in }
        #expect(recorder.recordingAction == nil)

        recorder.toggle(for: .maximize) { _ in }
        recorder.toggle(for: .leftHalf) { _ in }
        #expect(recorder.recordingAction == .leftHalf)
        recorder.cancel()
    }

    @Test func aWellKnownShortcutIsOnlyAcceptedWhenPressedTwice() throws {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .maximize) { committed.append($0) }

        #expect(recorder.handle(keyDown(keyQ, [.command])) == nil)
        #expect(committed.isEmpty)
        #expect(recorder.recordingAction == .maximize)
        #expect(try #require(recorder.warning).contains("usually quits the app"))
        #expect(recorder.hint == "Again to confirm")

        // Letting go of ⌘ must not wipe the request to confirm.
        _ = recorder.handle(keyEvent(.flagsChanged, 55, []))
        #expect(recorder.hint == "Again to confirm")
        #expect(recorder.warning != nil)

        #expect(recorder.handle(keyDown(keyQ, [.command])) == nil)
        #expect(committed == [KeyCombo(keyCode: keyQ, modifiers: [.command])])
        #expect(recorder.recordingAction == nil)
        #expect(recorder.warning == nil)
    }

    @Test func afterAWarningOtherKeysAreJudgedOnTheirOwn() throws {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .maximize) { committed.append($0) }

        _ = recorder.handle(keyDown(keyQ, [.command]))
        // Another well-known shortcut gets its own warning rather than counting as the confirmation.
        _ = recorder.handle(keyDown(keyC, [.command]))
        #expect(committed.isEmpty)
        #expect(try #require(recorder.warning).contains("usually copies"))

        // An ordinary shortcut is recorded at once.
        _ = recorder.handle(keyDown(keyT, [.control, .option]))
        #expect(committed == [KeyCombo(keyCode: keyT, modifiers: controlOption)])
        #expect(recorder.warning == nil)
    }

    @Test func escapeAfterAWarningRecordsNothing() {
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .maximize) { committed.append($0) }

        _ = recorder.handle(keyDown(keyQ, [.command]))
        _ = recorder.handle(keyDown(KeyCode.escape))
        #expect(committed.isEmpty)
        #expect(recorder.recordingAction == nil)
        #expect(recorder.warning == nil)
    }

    @Test func theFirstDefaultsNowAskFirst() throws {
        // ⌘↩ and ⇧⌘← were Cutter's first defaults and got in the way of other apps.
        let recorder = makeRecorder()
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .maximize) { committed.append($0) }

        _ = recorder.handle(keyDown(KeyCode.returnKey, [.command]))
        #expect(try #require(recorder.warning).contains("sends or submits"))
        _ = recorder.handle(keyDown(KeyCode.leftArrow, [.command, .shift]))
        #expect(try #require(recorder.warning).contains("selects to the start or end of the line"))
        #expect(committed.isEmpty)
        recorder.cancel()
    }

    @Test func lettersFollowTheKeyboardLayout() throws {
        // On a French keyboard the key in the US Q position types A.
        let recorder = makeRecorder(layout: [keyQ: "a", keyA: "q"])
        var committed: [KeyCombo?] = []
        recorder.toggle(for: .maximize) { committed.append($0) }

        _ = recorder.handle(keyDown(keyQ, [.command]))
        #expect(try #require(recorder.warning).contains("selects everything"))
        _ = recorder.handle(keyDown(keyA, [.command]))
        #expect(try #require(recorder.warning).contains("quits the app"))
        #expect(committed.isEmpty)
        recorder.cancel()
    }

    @Test func theDefaultShortcutsAreRecordedWithoutAWarning() {
        for (action, combo) in ShortcutConfiguration.defaultShortcuts {
            let recorder = makeRecorder()
            var committed: [KeyCombo?] = []
            recorder.toggle(for: action) { committed.append($0) }
            _ = recorder.handle(keyDown(combo.keyCode, combo.modifiers.eventFlags))
            #expect(committed == [combo])
        }
    }
}

@MainActor
@Suite struct AppModelTests {
    @Test func changesAreSavedAndLoadedByTheNextLaunch() {
        let storage = InMemoryShortcutStorage()
        let commandOptionT = KeyCombo(keyCode: keyT, modifiers: [.command, .option])

        let firstLaunch = makeModel(storage: storage)
        firstLaunch.setShortcut(commandOptionT, for: .topLeft)
        firstLaunch.setShortcut(nil, for: .rightHalf)

        let secondLaunch = makeModel(storage: storage)
        #expect(secondLaunch.configuration.shortcut(for: .topLeft) == commandOptionT)
        #expect(secondLaunch.configuration.shortcut(for: .rightHalf) == nil)
        #expect(secondLaunch.configuration.shortcut(for: .maximize) == controlCommandReturn)
    }

    @Test func takingAnotherActionsShortcutIsExplained() {
        let model = makeModel()
        model.setShortcut(controlCommandReturn, for: .toggleFullScreen)
        #expect(model.configuration.shortcut(for: .maximize) == nil)
        #expect(model.notice == "⌃⌘↩ now triggers Toggle Full Screen instead of Maximize.")

        model.resetToDefaults()
        #expect(model.notice == nil)
        #expect(model.configuration.isDefault)
    }
}

@MainActor
@Suite struct GlobalShortcutLifecycleTests {
    /// Without Accessibility access a window shortcut would swallow its keys and do
    /// nothing. Showing the screenshots needs no such access, so its shortcut stays live.
    @Test func windowShortcutsAreRegisteredOnlyWhileAccessibilityAccessIsGranted() {
        let hotKeys = FakeHotKeys()
        var isTrusted = false
        let model = makeModel(hotKeys: hotKeys) { isTrusted }
        #expect(hotKeys.registered == screenshotsShortcutOnly)

        isTrusted = true
        model.permission.refresh()
        #expect(hotKeys.registered == ShortcutConfiguration.defaultShortcuts)

        isTrusted = false
        model.permission.refresh()
        #expect(hotKeys.registered == screenshotsShortcutOnly)
    }

    @Test func aChangedShortcutIsRegisteredAtOnce() {
        let hotKeys = FakeHotKeys()
        let model = makeModel(hotKeys: hotKeys)
        let combo = KeyCombo(keyCode: keyT, modifiers: controlOption)

        model.setShortcut(combo, for: .topLeft)
        #expect(hotKeys.registered[.topLeft] == combo)

        model.setShortcut(nil, for: .maximize)
        #expect(hotKeys.registered[.maximize] == nil)
        #expect(hotKeys.registered.count == defaultCount)
    }

    @Test func recordingPausesTheShortcuts() {
        let hotKeys = FakeHotKeys()
        let model = makeModel(hotKeys: hotKeys)

        model.recorder.toggle(for: .maximize) { _ in }
        #expect(hotKeys.registered.isEmpty)

        model.recorder.cancel()
        #expect(hotKeys.registered == ShortcutConfiguration.defaultShortcuts)
    }

    /// The menu items answer to the same keys as the global shortcuts. With both live, one
    /// key press could run an action twice, and Toggle Full Screen would undo itself.
    @Test func theOpenMenuTakesOverFromTheGlobalShortcuts() {
        let hotKeys = FakeHotKeys()
        let model = makeModel(hotKeys: hotKeys)
        let controller = StatusMenuController(model: model) {}
        let menu = NSMenu()
        #expect(hotKeys.registered.count == defaultCount)

        controller.menuWillOpen(menu)
        #expect(hotKeys.registered.isEmpty)

        // Settings changed while the menu is open do not bring them back early.
        model.setShortcut(KeyCombo(keyCode: keyT, modifiers: controlOption), for: .topLeft)
        #expect(hotKeys.registered.isEmpty)

        controller.menuDidClose(menu)
        #expect(hotKeys.registered.count == defaultCount + 1)
    }

    @Test func closingTheMenuDoesNotRegisterWindowShortcutsWithoutAccess() {
        let hotKeys = FakeHotKeys()
        let model = makeModel(hotKeys: hotKeys) { false }
        model.menuDidOpen()
        #expect(hotKeys.registered.isEmpty)
        model.menuDidClose()
        #expect(hotKeys.registered == screenshotsShortcutOnly)
    }

    @Test func theEmojiShortcutOpensThePickerAndMovesNoWindow() {
        let hotKeys = FakeHotKeys()
        var performed: [WindowAction] = []
        var shown = 0
        var toggles = 0
        let model = makeModel(hotKeys: hotKeys, act: { performed.append($0) })
        model.showEmojiAndSymbols = { shown += 1 }
        model.toggleRecentScreenshots = { toggles += 1 }

        #expect(hotKeys.registered[.emojiAndSymbols] == KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand))
        hotKeys.onHotKey?(.emojiAndSymbols)
        #expect(shown == 1)
        #expect(toggles == 0)
        #expect(performed.isEmpty)
    }

    @Test func theClipboardShortcutShowsTheHistoryAndMovesNoWindow() {
        let hotKeys = FakeHotKeys()
        var performed: [WindowAction] = []
        var toggles = 0
        var others = 0
        let model = makeModel(hotKeys: hotKeys, act: { performed.append($0) })
        model.toggleClipboardHistory = { toggles += 1 }
        model.toggleRecentScreenshots = { others += 1 }
        model.showEmojiAndSymbols = { others += 1 }

        #expect(hotKeys.registered[.clipboardHistory] == KeyCombo(keyCode: KeyCode.v, modifiers: controlCommand))
        hotKeys.onHotKey?(.clipboardHistory)
        #expect(toggles == 1)
        #expect(others == 0)
        #expect(performed.isEmpty)
    }

    @Test func theScreenshotsShortcutShowsThePanelAndMovesNoWindow() {
        let hotKeys = FakeHotKeys()
        var performed: [WindowAction] = []
        var toggles = 0
        let model = makeModel(hotKeys: hotKeys, act: { performed.append($0) })
        model.toggleRecentScreenshots = { toggles += 1 }

        hotKeys.onHotKey?(.recentScreenshots)
        #expect(toggles == 1)
        #expect(performed.isEmpty)
    }

    @Test func aShortcutMacOSRejectsIsReportedWithItsStatus() {
        let hotKeys = FakeHotKeys()
        hotKeys.rejecting = [.maximize: OSStatus(eventHotKeyExistsErr)]
        let model = makeModel(hotKeys: hotKeys)

        #expect(model.failedRegistrations == [.maximize: OSStatus(eventHotKeyExistsErr)])
        #expect(hotKeys.registered.count == defaultCount - 1)

        hotKeys.rejecting = [:]
        model.setShortcut(KeyCombo(keyCode: keyT, modifiers: controlOption), for: .maximize)
        #expect(model.failedRegistrations.isEmpty)
    }

    @Test func aGlobalShortcutRunsItsAction() {
        let hotKeys = FakeHotKeys()
        var performed: [WindowAction] = []
        let model = makeModel(hotKeys: hotKeys, act: { performed.append($0) })

        hotKeys.onHotKey?(.nextDisplay)
        #expect(performed == [.nextDisplay])
        withExtendedLifetime(model) {}
    }

    @Test func anActionThatFindsAccessibilityAccessGoneOpensTheSettings() {
        let hotKeys = FakeHotKeys()
        let model = makeModel(hotKeys: hotKeys, act: { _ in throw WindowManagerError.accessibilityNotGranted })
        var settingsRequests = 0
        model.showSettings = { settingsRequests += 1 }

        hotKeys.onHotKey?(.maximize)
        #expect(settingsRequests == 1)
    }
}

@MainActor
@Suite struct SettingsWindowTests {
    /// The window is built and not shown. Like Cutter's panels, it is set to appear and
    /// close without the system's fade or scale.
    @Test func theSettingsWindowDoesNotAnimate() {
        let window = SettingsWindowController(model: makeModel()).makeWindow()
        #expect(window.animationBehavior == .none)
        #expect(!window.isVisible)
    }
}

@MainActor
@Suite struct StatusMenuTests {
    private func menu(for model: AppModel, screens: Int = 2) -> NSMenu {
        let menu = NSMenu()
        StatusMenuController(model: model, screenCount: { screens }) {}.menuNeedsUpdate(menu)
        return menu
    }

    @Test func listsEveryActionWithItsShortcut() throws {
        let menu = menu(for: makeModel())
        for action in WindowAction.allCases {
            let item = try #require(menu.item(withTitle: action.title))
            #expect(item.isEnabled)
        }

        let maximize = try #require(menu.item(withTitle: "Maximize"))
        #expect(maximize.keyEquivalent == "\r")
        #expect(maximize.keyEquivalentModifierMask == [.control, .command])

        let leftHalf = try #require(menu.item(withTitle: "Left Half"))
        #expect(leftHalf.keyEquivalent.unicodeScalars.first?.value == UInt32(NSLeftArrowFunctionKey))
        #expect(leftHalf.keyEquivalentModifierMask == [.control, .command])

        let previousDisplay = try #require(menu.item(withTitle: "Move to Previous Display"))
        #expect(previousDisplay.keyEquivalent.unicodeScalars.first?.value == UInt32(NSUpArrowFunctionKey))
        #expect(previousDisplay.keyEquivalentModifierMask == [.control, .command])

        let nextDisplay = try #require(menu.item(withTitle: "Move to Next Display"))
        #expect(nextDisplay.keyEquivalent.unicodeScalars.first?.value == UInt32(NSDownArrowFunctionKey))
        #expect(nextDisplay.keyEquivalentModifierMask == [.control, .command])

        #expect(try #require(menu.item(withTitle: "Top Half")).keyEquivalent == "")
        #expect(try #require(menu.item(withTitle: "Bottom Half")).keyEquivalent == "")
        #expect(try #require(menu.item(withTitle: "Top Left")).keyEquivalent == "")
        #expect(try #require(menu.item(withTitle: "Toggle Full Screen")).keyEquivalent == "")
        #expect(menu.item(withTitle: "Settings…") != nil)
        #expect(menu.item(withTitle: "Quit Cutter") != nil)
        #expect(menu.item(withTitle: "Allow Accessibility Access…") == nil)
    }

    @Test func withOneDisplayTheDisplayMovesAreDisabled() throws {
        let menu = menu(for: makeModel(), screens: 1)
        #expect(try #require(menu.item(withTitle: "Move to Previous Display")).isEnabled == false)
        #expect(try #require(menu.item(withTitle: "Move to Next Display")).isEnabled == false)
        #expect(try #require(menu.item(withTitle: "Maximize")).isEnabled)
    }

    @Test func withoutAccessibilityAccessActionsAreDisabledAndTheMenuSaysWhy() throws {
        let menu = menu(for: makeModel { false })
        #expect(menu.items.first?.title == "Allow Accessibility Access…")
        for action in WindowAction.allCases {
            // Showing the screenshots controls no window, so it stays available.
            #expect(try #require(menu.item(withTitle: action.title)).isEnabled == !action.needsAccessibility)
        }
        #expect(try #require(menu.item(withTitle: "Show Recent Screenshots")).isEnabled)
        #expect(try #require(menu.item(withTitle: "Settings…")).isEnabled)
    }
}

@Suite struct KeyComboFormatterTests {
    @Test func defaultShortcutsReadAsInMenus() {
        let expected: [WindowAction: String] = [
            .maximize: "⌃⌘↩",
            .leftHalf: "⌃⌘←",
            .rightHalf: "⌃⌘→",
            .previousDisplay: "⌃⌘↑",
            .nextDisplay: "⌃⌘↓",
        ]
        // The other three defaults, for the screenshots, the emoji picker and the
        // clipboard history, are letter keys and read differently on other keyboard
        // layouts. Their modifiers do not.
        let defaults = ShortcutConfiguration.defaultShortcuts
        #expect(defaults.count == expected.count + 3)
        #expect(defaults[.clipboardHistory]?.modifiers.symbols == "⌃⌘")
        #expect(defaults[.emojiAndSymbols]?.modifiers.symbols == "⌃⌘")
        #expect(defaults[.recentScreenshots]?.modifiers.symbols == "⌃⌘")
        for (action, string) in expected {
            let combo = defaults[action]
            #expect(combo.map(KeyComboFormatter.string(for:)) == string)
        }
        #expect(KeyComboFormatter.string(for: KeyCombo(keyCode: KeyCode.leftArrow, modifiers: [.command, .shift])) == "⇧⌘←")
    }

    @Test func modifiersConvertToCarbonAndBack() {
        let modifiers: KeyCombo.Modifiers = [.command, .shift]
        #expect(modifiers.carbonFlags == UInt32(cmdKey | shiftKey))
        #expect(KeyCombo.Modifiers([.control, .option]).carbonFlags == UInt32(controlKey | optionKey))
        #expect(ShortcutConfiguration.defaultModifiers.carbonFlags == UInt32(controlKey | cmdKey))
        #expect(KeyCombo.Modifiers(modifiers.eventFlags) == modifiers)
        #expect(KeyCombo.Modifiers([.command, .capsLock, .numericPad, .function]) == [.command])
    }
}

// MARK: - Menu bar cleanup in the app: the action, the settings, the menu, the clicks

@MainActor
@Suite struct MenuBarCleanupInTheAppTests {
    private func makeModel(
        storage: InMemoryShortcutStorage = InMemoryShortcutStorage(),
        hotKeys: FakeHotKeys = FakeHotKeys(),
        act: @escaping (WindowAction) throws -> Void = { _ in },
        isTrusted: @escaping () -> Bool = { true }
    ) -> AppModel {
        AppModel(
            store: ShortcutStore(storage: storage),
            menuBarStore: MenuBarCleanupStore(storage: storage),
            permission: AccessibilityPermission(check: isTrusted),
            hotKeys: hotKeys,
            act: act
        )
    }

    private func menu(for model: AppModel) -> NSMenu {
        let menu = NSMenu()
        StatusMenuController(model: model, screenCount: { 2 }) {}.menuNeedsUpdate(menu)
        return menu
    }

    private func mouse(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    // MARK: The action

    @Test func theActionGoesToTheMenuBarAndMovesNoWindow() {
        var performed: [WindowAction] = []
        var toggles = 0
        var others = 0
        let model = makeModel(act: { performed.append($0) })
        model.toggleHiddenMenuBarIcons = { toggles += 1 }
        model.showAllMenuBarIcons = { others += 1 }
        model.toggleRecentScreenshots = { others += 1 }
        model.toggleClipboardHistory = { others += 1 }
        model.copyTextFromScreenRegion = { others += 1 }

        model.perform(.toggleHiddenMenuBarIcons)

        #expect(toggles == 1)
        #expect(others == 0)
        #expect(performed.isEmpty)
    }

    /// It has no shortcut until one is chosen, and a chosen one is live without
    /// Accessibility access, which hiding menu bar icons does not take.
    @Test func itsShortcutWorksWithoutAccessibilityAccess() {
        let hotKeys = FakeHotKeys()
        var toggles = 0
        let model = makeModel(hotKeys: hotKeys, isTrusted: { false })
        model.toggleHiddenMenuBarIcons = { toggles += 1 }
        #expect(hotKeys.registered[.toggleHiddenMenuBarIcons] == nil)

        let combo = KeyCombo(keyCode: KeyCode.space, modifiers: controlOption)
        model.setShortcut(combo, for: .toggleHiddenMenuBarIcons)

        #expect(hotKeys.registered[.toggleHiddenMenuBarIcons] == combo)
        hotKeys.onHotKey?(.toggleHiddenMenuBarIcons)
        #expect(toggles == 1)
        // The window shortcuts are off without the access; this one is not among them.
        #expect(hotKeys.registered[.maximize] == nil)
    }

    // MARK: The settings

    @Test func theSettingsStartAtTheirDefaultsAndAreSavedOnChange() {
        let storage = InMemoryShortcutStorage()
        let model = makeModel(storage: storage)
        #expect(model.menuBar == MenuBarCleanupConfiguration())
        var told: [MenuBarCleanupConfiguration] = []
        model.menuBarDidChange = { told.append($0) }

        var changed = model.menuBar
        changed.autoRehideDelay = .thirtySeconds
        changed.alwaysHiddenEnabled = true
        model.setMenuBar(changed)

        #expect(model.menuBar == changed)
        #expect(told == [changed])
        #expect(MenuBarCleanupStore(storage: storage).load() == changed)
        // A model made later reads what was saved.
        #expect(makeModel(storage: storage).menuBar == changed)

        // Set to what it already is: nothing is told again.
        model.setMenuBar(changed)
        #expect(told.count == 1)
    }

    @Test func whoeverTidiesIsToldWhenCuttersMenuOpensAndCloses() {
        let model = makeModel()
        var changes: [Bool] = []
        model.menuOpenDidChange = { changes.append($0) }
        model.menuDidOpen()
        model.menuDidClose()
        #expect(changes == [true, false])
    }

    // MARK: The menu

    @Test func theMenuHasTheToggleInAGroupOfItsOwn() throws {
        let menu = menu(for: makeModel())
        let toggle = try #require(menu.item(withTitle: "Toggle Hidden Menu Bar Icons"))
        #expect(toggle.isEnabled)
        #expect(toggle.keyEquivalent == "")
        #expect(toggle.image != nil)
        let index = menu.index(of: toggle)
        #expect(menu.items[index - 1].isSeparatorItem)
        #expect(menu.items[index - 2].title == "Capture and Mark Up")
        #expect(menu.items[index + 1].isSeparatorItem)
        #expect(menu.items[index + 2].title == "Settings…")
        // Without a second divider there is nothing more to show.
        #expect(menu.item(withTitle: "Show All Menu Bar Icons") == nil)
    }

    @Test func withASecondDividerTheMenuCanShowEverything() throws {
        let model = makeModel()
        var configuration = model.menuBar
        configuration.alwaysHiddenEnabled = true
        model.setMenuBar(configuration)
        var shown = 0
        model.showAllMenuBarIcons = { shown += 1 }

        // A menu item does not keep its target alive; the test does.
        let menu = NSMenu()
        let controller = StatusMenuController(model: model, screenCount: { 2 }) {}
        controller.menuNeedsUpdate(menu)
        let toggle = try #require(menu.item(withTitle: "Toggle Hidden Menu Bar Icons"))
        let showAll = try #require(menu.item(withTitle: "Show All Menu Bar Icons"))
        #expect(menu.index(of: showAll) == menu.index(of: toggle) + 1)
        #expect(showAll.isEnabled)

        _ = showAll.target?.perform(showAll.action, with: showAll)
        #expect(shown == 1)
    }

    @Test func withTheTidyingOffTheToggleIsDisabledAndShowAllIsGone() throws {
        let model = makeModel()
        var configuration = model.menuBar
        configuration.isEnabled = false
        configuration.alwaysHiddenEnabled = true
        model.setMenuBar(configuration)

        let menu = menu(for: model)
        #expect(try #require(menu.item(withTitle: "Toggle Hidden Menu Bar Icons")).isEnabled == false)
        #expect(menu.item(withTitle: "Show All Menu Bar Icons") == nil)
        #expect(try #require(menu.item(withTitle: "Show Recent Screenshots")).isEnabled)
    }

    @Test func choosingTheToggleInTheMenuRunsIt() throws {
        let model = makeModel()
        var toggles = 0
        model.toggleHiddenMenuBarIcons = { toggles += 1 }
        let menu = NSMenu()
        let controller = StatusMenuController(model: model, screenCount: { 2 }, currentEvent: { nil }) {}
        controller.menuNeedsUpdate(menu)
        let toggle = try #require(menu.item(withTitle: "Toggle Hidden Menu Bar Icons"))
        _ = toggle.target?.perform(toggle.action, with: toggle)
        #expect(toggles == 1)
    }

    // MARK: Clicks on the icon

    @Test func aLeftClickOpensTheListAndTheRightButtonOrControlOpensTheMenu() {
        let on = MenuBarCleanupConfiguration()
        #expect(StatusMenuController.click(for: mouse(.leftMouseUp), configuration: on) == .openDropdown)
        #expect(StatusMenuController.click(for: mouse(.rightMouseUp), configuration: on) == .openMenu)
        #expect(StatusMenuController.click(for: mouse(.leftMouseUp, [.control]), configuration: on) == .openMenu)
        // ⌥ means nothing without a second divider.
        #expect(StatusMenuController.click(for: mouse(.leftMouseUp, [.option]), configuration: on) == .openDropdown)
        // No event to go by, as when the button is pressed through Accessibility: the list.
        #expect(StatusMenuController.click(for: nil, configuration: on) == .openDropdown)
    }

    @Test func optionClickShowsEverythingWithASecondDivider() {
        var configuration = MenuBarCleanupConfiguration()
        configuration.alwaysHiddenEnabled = true
        #expect(StatusMenuController.click(for: mouse(.leftMouseUp, [.option]), configuration: configuration) == .revealAll)
        #expect(StatusMenuController.click(for: mouse(.leftMouseUp), configuration: configuration) == .openDropdown)
        #expect(StatusMenuController.click(for: mouse(.rightMouseUp, [.option]), configuration: configuration) == .openMenu)
    }

    @Test func withTheTidyingOffEveryClickOpensTheMenuAsBefore() {
        var off = MenuBarCleanupConfiguration()
        off.isEnabled = false
        for event in [mouse(.leftMouseUp), mouse(.rightMouseUp), mouse(.leftMouseUp, [.option]), mouse(.leftMouseUp, [.control])] {
            #expect(StatusMenuController.click(for: event, configuration: off) == .openMenu)
        }
    }

    /// What a click leads to, without an icon in the menu bar to click on.
    @Test func aListClickAndAShowAllClickReachTheirDoings() {
        let model = makeModel()
        var lists = 0
        var toggles = 0
        var shown = 0
        model.toggleMenuBarDropdown = { lists += 1 }
        model.toggleHiddenMenuBarIcons = { toggles += 1 }
        model.showAllMenuBarIcons = { shown += 1 }
        let controller = StatusMenuController(model: model, screenCount: { 2 }) {}

        controller.perform(.openDropdown)
        #expect(lists == 1)
        // The list, not the switch in the menu bar itself.
        #expect(toggles == 0)
        #expect(shown == 0)
        controller.perform(.revealAll)
        #expect(shown == 1)
        // Nothing is in the menu bar in a test, so there is no menu to open and no
        // frame to report.
        controller.perform(.openMenu)
        #expect(controller.iconFrame == nil)
        controller.updateClickRouting()
        controller.remove()
    }

    // MARK: Settings window and diagnose

    @Test func askingWhetherTheSettingsAreOpenDoesNotMakeTheWindow() {
        let settings = SettingsWindowController(model: makeModel())
        #expect(!settings.isOpen)
        // The window is made when asked for, and is not on screen until shown.
        _ = settings.window
        #expect(!settings.isOpen)
    }

    @Test func theSetupTipSaysHowToHideAndHowToSeeThem() {
        #expect(SettingsView.menuBarTip == "Hold ⌘ and drag icons left of the divider to hide them. Left-click Cutter to list them; right-click for menu.")
    }

    @Test func diagnoseSaysHowHighEachMenuBarIsAndHowMuchRoomTheIconsHave() {
        let notched = MenuBarScreen(
            frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
            safeAreaTop: 32,
            topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
            topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
        )
        let wide = MenuBarScreen(
            frame: CGRect(x: -400, y: 1000, width: 3000, height: 1300),
            visibleFrame: CGRect(x: -400, y: 1000, width: 3000, height: 1270)
        )
        let hidden = MenuBarScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))

        #expect(CommandLineTool.menuBarLines(for: [notched, wide, hidden]) == [
            "1. 33 pt high; camera housing: yes, with 700 pt of menu bar right of it",
            "2. 30 pt high; camera housing: no, all 3000 pt shared with the menus of the app in front",
            "3. 0 pt high (hidden, or none on this display); camera housing: no, all 1440 pt shared with the menus of the app in front",
        ])
    }

    @Test func diagnoseSaysWhatTheMenuBarSettingsAre() {
        let screens = [
            MenuBarScreen(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967)),
            MenuBarScreen(frame: CGRect(x: -400, y: 1000, width: 3000, height: 1300), visibleFrame: CGRect(x: -400, y: 1000, width: 3000, height: 1270)),
        ]
        let on = CommandLineTool.menuBarCleanupLines(MenuBarCleanupConfiguration(), screens: screens)
        #expect(on[0] == "Menu bar cleanup: on; hides again after: 10 seconds; hides at launch: yes; second divider: no; shows on resting: no; shows on scrolling: no")
        #expect(on[1] == "  A hiding divider is 6000 pt long with these displays.")
        #expect(on.last?.contains("System Settings > Menu Bar > Allow in the Menu Bar") == true)

        var off = MenuBarCleanupConfiguration()
        off.isEnabled = false
        let lines = CommandLineTool.menuBarCleanupLines(off, screens: screens)
        #expect(lines.first == "Menu bar cleanup: off")
        // The note about macOS's own switch is there either way.
        #expect(lines.last?.contains("Allow in the Menu Bar") == true)
    }
}
