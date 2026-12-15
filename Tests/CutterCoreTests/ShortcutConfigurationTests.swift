import Foundation
import Testing

@testable import CutterCore

private let controlCommand: KeyCombo.Modifiers = [.control, .command]
private let controlOption: KeyCombo.Modifiers = [.control, .option]
private let controlCommandReturn = KeyCombo(keyCode: KeyCode.returnKey, modifiers: controlCommand)
private let controlCommandLeft = KeyCombo(keyCode: KeyCode.leftArrow, modifiers: controlCommand)
private let controlCommandRight = KeyCombo(keyCode: KeyCode.rightArrow, modifiers: controlCommand)
private let controlCommandUp = KeyCombo(keyCode: KeyCode.upArrow, modifiers: controlCommand)
private let controlCommandDown = KeyCombo(keyCode: KeyCode.downArrow, modifiers: controlCommand)
private let commandReturn = KeyCombo(keyCode: KeyCode.returnKey, modifiers: [.command])
private let commandShiftLeft = KeyCombo(keyCode: KeyCode.leftArrow, modifiers: [.command, .shift])
private let commandShiftRight = KeyCombo(keyCode: KeyCode.rightArrow, modifiers: [.command, .shift])
private let commandOptionF = KeyCombo(keyCode: 3, modifiers: [.command, .option])

@Suite struct ShortcutConfigurationTests {
    @Test func defaultsAreControlCommandWithReturnTheArrowsAndThreeLetters() {
        let configuration = ShortcutConfiguration()
        #expect(configuration.shortcut(for: .maximize) == controlCommandReturn)
        #expect(configuration.shortcut(for: .leftHalf) == controlCommandLeft)
        #expect(configuration.shortcut(for: .rightHalf) == controlCommandRight)
        #expect(configuration.shortcut(for: .previousDisplay) == controlCommandUp)
        #expect(configuration.shortcut(for: .nextDisplay) == controlCommandDown)
        #expect(configuration.shortcut(for: .recentScreenshots) == KeyCombo(keyCode: KeyCode.s, modifiers: controlCommand))

        #expect(configuration.shortcut(for: .emojiBar) == KeyCombo(keyCode: KeyCode.e, modifiers: [.command, .shift]))
        #expect(configuration.shortcut(for: .emojiAndSymbols) == KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand))

        let assigned = configuration.assignments.map(\.action)
        #expect(configuration.shortcut(for: .clipboardHistory) == KeyCombo(keyCode: KeyCode.v, modifiers: controlCommand))
        #expect(assigned == [.maximize, .leftHalf, .rightHalf, .previousDisplay, .nextDisplay, .recentScreenshots, .emojiBar, .emojiAndSymbols, .clipboardHistory])
        #expect(configuration.isDefault)
    }

    @Test func everyDefaultUsesControlCommandExceptEmojiSearchOnCommandShift() {
        #expect(ShortcutConfiguration.defaultModifiers == controlCommand)
        for (action, combo) in ShortcutConfiguration.defaultShortcuts {
            if action == .emojiBar {
                #expect(combo.modifiers == [.command, .shift])
            } else {
                #expect(combo.modifiers == controlCommand)
            }
        }
    }

    /// A default can arrive, or move, in a later version. Someone who has already put
    /// ⌃⌘E on another action keeps it there, and the emoji picker then has no default.
    @Test func aSavedControlCommandEKeepsItsActionWhenTheEmojiDefaultArrives() throws {
        let json = #"{"topRight":{"combo":{"keyCode":14,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topRight) == KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand))
        #expect(decoded.shortcut(for: .emojiAndSymbols) == nil)
    }

    /// A shortcut saved for the picker itself is what it answers to, whatever the
    /// default is, and takes nothing from the other actions.
    @Test func aShortcutSavedForTheEmojiPickerWinsOverItsDefault() throws {
        let json = #"{"emojiAndSymbols":{"combo":{"keyCode":14,"modifiers":5}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .emojiAndSymbols) == KeyCombo(keyCode: KeyCode.e, modifiers: [.control, .shift]))
        #expect(decoded.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand)) == nil)
        #expect(decoded.shortcut(for: .maximize) == ShortcutConfiguration.defaultShortcuts[.maximize])
    }

    /// The same for the clipboard history: someone who has already put ⌃⌘V on another
    /// action keeps it there, and no two actions share it.
    @Test func aSavedControlCommandVKeepsItsActionWhenTheClipboardDefaultArrives() throws {
        let json = #"{"bottomLeft":{"combo":{"keyCode":9,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        let controlCommandV = KeyCombo(keyCode: KeyCode.v, modifiers: controlCommand)
        #expect(decoded.shortcut(for: .bottomLeft) == controlCommandV)
        #expect(decoded.shortcut(for: .clipboardHistory) == nil)
        #expect(decoded.action(for: controlCommandV) == .bottomLeft)
    }

    @Test func theClipboardHistoryHasANameAndNeedsNoSecondDisplay() {
        #expect(WindowAction.clipboardHistory.title == "Show Clipboard History")
        #expect(WindowAction.clipboardHistory.rawValue == "clipboardHistory")
        #expect(WindowAction.clipboardHistory.behavior == .showClipboardHistory)
        #expect(!WindowAction.clipboardHistory.movesBetweenDisplays)
    }

    /// Control-Shift-E was the picker's default for a short while, and Control-Option-E
    /// after it. Both are nobody's now.
    @Test func thePickersEarlierDefaultsAreNoDefault() {
        let configuration = ShortcutConfiguration()
        #expect(configuration.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: [.control, .shift])) == nil)
        #expect(configuration.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: controlOption)) == nil)
        #expect(configuration.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: controlCommand)) == .emojiAndSymbols)
    }

    @Test func theEmojiPickerIsCalledWhatMacOSCallsIt() {
        #expect(WindowAction.emojiAndSymbols.title == "Show Emoji & Symbols")
        #expect(WindowAction.emojiAndSymbols.rawValue == "emojiAndSymbols")
        #expect(Array(WindowAction.allCases.suffix(4).prefix(2)) == [.emojiAndSymbols, .clipboardHistory])
        #expect(!WindowAction.emojiAndSymbols.movesBetweenDisplays)
    }

    /// And for the screenshots panel: someone who has already put ⌃⌘S on another action
    /// keeps it there.
    @Test func aSavedControlCommandSKeepsItsActionWhenTheScreenshotsDefaultArrives() throws {
        let json = #"{"topLeft":{"combo":{"keyCode":1,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topLeft) == KeyCombo(keyCode: KeyCode.s, modifiers: controlCommand))
        #expect(decoded.shortcut(for: .recentScreenshots) == nil)
    }

    /// The screenshots panel moves no window. The emoji picker has a way that needs no
    /// access, so its shortcut stays live without it too.
    @Test func onlyWhatMovesAWindowNeedsAccessibilityAccess() {
        for action in WindowAction.allCases {
            let movesNoWindow: [WindowAction] = [.recentScreenshots, .emojiBar, .emojiAndSymbols, .clipboardHistory, .ocrScreenRegion, .captureAndMarkUp]
            #expect(action.needsAccessibility == !movesNoWindow.contains(action))
        }
    }

    @Test func topAndBottomHalfCornersAndFullScreenHaveNoDefault() {
        let configuration = ShortcutConfiguration()
        let unassigned: [WindowAction] = [.topHalf, .bottomHalf, .topLeft, .topRight, .bottomLeft, .bottomRight, .toggleFullScreen]
        for action in unassigned {
            #expect(configuration.shortcut(for: action) == nil)
        }
    }

    @Test func noTwoDefaultsShareAShortcut() {
        let combos = Array(ShortcutConfiguration.defaultShortcuts.values)
        #expect(Set(combos).count == combos.count)
    }

    /// ⌘↩ and ⇧⌘←/→ were the first defaults and took over keys apps rely on. No default
    /// is one of them, and none is a shortcut Cutter itself knows macOS or most apps to
    /// use: the recorder would ask before accepting such a one.
    @Test func noDefaultIsAShortcutThatIsAlreadyInCommonUse() {
        let configuration = ShortcutConfiguration()
        for combo in [commandReturn, commandShiftLeft, commandShiftRight] {
            #expect(configuration.action(for: combo) == nil)
        }
        // What the letter keys type on a US keyboard.
        let letters: [UInt16: String] = [KeyCode.s: "s", KeyCode.e: "e", KeyCode.v: "v"]
        for (action, combo) in configuration.assignments {
            #expect(WellKnownShortcut.usualMeaning(of: combo, character: letters[combo.keyCode]) == nil, "\(action)")
        }
        // Control and Command do have common uses on other keys, which are no default.
        #expect(WellKnownShortcut.usualMeaning(of: KeyCombo(keyCode: 12, modifiers: controlCommand), character: "q") != nil)
        #expect(WellKnownShortcut.usualMeaning(of: KeyCombo(keyCode: 3, modifiers: controlCommand), character: "f") != nil)
    }

    /// The defaults were Control and Option before they were Control and Command. Those
    /// combinations are nobody's now, unless they were chosen.
    @Test func theEarlierControlOptionDefaultsAreNoDefault() {
        let configuration = ShortcutConfiguration()
        for combo in ShortcutConfiguration.defaultShortcuts.values {
            #expect(configuration.action(for: KeyCombo(keyCode: combo.keyCode, modifiers: controlOption)) == nil)
        }
    }

    /// Only chosen shortcuts are stored. So a setup that never chose one has moved with
    /// the defaults, and one that chose a Control-Option shortcut, also one that was a
    /// default then, has kept exactly that.
    @Test func chosenControlOptionShortcutsStayAndTheRestMovesWithTheDefaults() throws {
        // Chosen while the defaults were Control and Option: ⌃⌥↩ for Maximize, recorded
        // by hand, and ⌃⌥← given to Top Left, which took it from Left Half.
        let json = #"{"maximize":{"combo":{"keyCode":36,"modifiers":3}},"topLeft":{"combo":{"keyCode":123,"modifiers":3}},"leftHalf":{}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .maximize) == KeyCombo(keyCode: KeyCode.returnKey, modifiers: controlOption))
        #expect(decoded.shortcut(for: .topLeft) == KeyCombo(keyCode: KeyCode.leftArrow, modifiers: controlOption))
        // Left Half was left without a shortcut by that choice, and stays without.
        #expect(decoded.shortcut(for: .leftHalf) == nil)
        // What was never chosen has today's defaults.
        #expect(decoded.shortcut(for: .rightHalf) == controlCommandRight)
        #expect(decoded.shortcut(for: .previousDisplay) == controlCommandUp)
        #expect(decoded.shortcut(for: .clipboardHistory) == KeyCombo(keyCode: KeyCode.v, modifiers: controlCommand))
        // Today's default for Maximize is free: no action answers to it.
        #expect(decoded.action(for: controlCommandReturn) == nil)

        let combos = decoded.assignments.map(\.combo)
        #expect(Set(combos).count == combos.count)
    }

    @Test func assigningAndClearing() {
        var configuration = ShortcutConfiguration()
        #expect(configuration.setShortcut(commandOptionF, for: .toggleFullScreen) == nil)
        #expect(configuration.shortcut(for: .toggleFullScreen) == commandOptionF)
        #expect(configuration.action(for: commandOptionF) == .toggleFullScreen)
        #expect(!configuration.isDefault)

        configuration.setShortcut(nil, for: .maximize)
        #expect(configuration.shortcut(for: .maximize) == nil)
        #expect(configuration.action(for: controlCommandReturn) == nil)
    }

    @Test func aShortcutMovesToTheActionItIsAssignedTo() {
        var configuration = ShortcutConfiguration()
        let displaced = configuration.setShortcut(controlCommandReturn, for: .toggleFullScreen)
        #expect(displaced == .maximize)
        #expect(configuration.shortcut(for: .maximize) == nil)
        #expect(configuration.shortcut(for: .toggleFullScreen) == controlCommandReturn)
        #expect(configuration.action(for: controlCommandReturn) == .toggleFullScreen)
    }

    @Test func reassigningTheSameShortcutDisplacesNothing() {
        var configuration = ShortcutConfiguration()
        #expect(configuration.setShortcut(controlCommandReturn, for: .maximize) == nil)
        #expect(configuration.shortcut(for: .maximize) == controlCommandReturn)
    }

    @Test func resetRestoresDefaults() {
        var configuration = ShortcutConfiguration()
        configuration.setShortcut(nil, for: .maximize)
        configuration.setShortcut(commandOptionF, for: .toggleFullScreen)
        configuration.resetToDefaults()
        #expect(configuration == ShortcutConfiguration())
        #expect(configuration.isDefault)
    }

    @Test func survivesEncodingIncludingClearedShortcuts() throws {
        var configuration = ShortcutConfiguration()
        configuration.setShortcut(nil, for: .maximize)
        configuration.setShortcut(commandOptionF, for: .toggleFullScreen)

        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: data)
        #expect(decoded == configuration)
        #expect(decoded.shortcut(for: .maximize) == nil)
        #expect(decoded.shortcut(for: .toggleFullScreen) == commandOptionF)
        #expect(decoded.shortcut(for: .leftHalf) == controlCommandLeft)
    }

    @Test func ignoresActionsItDoesNotKnow() throws {
        let json = #"{"someFutureAction":{"combo":{"keyCode":0,"modifiers":8}},"toggleFullScreen":{"combo":{"keyCode":3,"modifiers":10}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .toggleFullScreen) == commandOptionF)
        #expect(decoded.assignments.count == ShortcutConfiguration.defaultShortcuts.count + 1)
    }

    /// Only the user's own changes are stored, so settings saved before the defaults
    /// changed do not carry the old defaults along.
    @Test func settingsSavedUnderTheOldDefaultsGetTheNewDefaults() throws {
        let nothingChanged = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data("{}".utf8))
        #expect(nothingChanged.isDefault)
        #expect(nothingChanged.shortcut(for: .maximize) == controlCommandReturn)

        // Saved by a build whose defaults were ⌘↩, ⇧⌘←, ⇧⌘→: the user had removed
        // Right Half's shortcut and touched nothing else.
        let json = #"{"rightHalf":{}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .rightHalf) == nil)
        #expect(decoded.shortcut(for: .maximize) == controlCommandReturn)
        #expect(decoded.shortcut(for: .leftHalf) == controlCommandLeft)
        #expect(decoded.action(for: commandReturn) == nil)
        #expect(decoded.action(for: commandShiftLeft) == nil)
    }

    @Test func aShortcutTheUserGaveToAnotherActionIsNotAlsoADefault() throws {
        // The user had put ⌃⌘↑ on Top Left before it became the default of "previous display".
        let json = #"{"topLeft":{"combo":{"keyCode":126,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topLeft) == controlCommandUp)
        #expect(decoded.shortcut(for: .previousDisplay) == nil)
        #expect(decoded.action(for: controlCommandUp) == .topLeft)
        #expect(decoded.shortcut(for: .nextDisplay) == controlCommandDown)

        let combos = decoded.assignments.map(\.combo)
        #expect(Set(combos).count == combos.count)
    }

    /// The two arrows that are the defaults for moving between displays, chosen for the
    /// halves: the halves keep them and the display moves have no shortcut.
    @Test func halvesTheUserSavedKeepTheirArrowsAndTheDisplayMovesStayUnassigned() throws {
        // The user had recorded both arrows for the halves themselves.
        let json = #"{"topHalf":{"combo":{"keyCode":126,"modifiers":9}},"bottomHalf":{"combo":{"keyCode":125,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topHalf) == controlCommandUp)
        #expect(decoded.shortcut(for: .bottomHalf) == controlCommandDown)
        #expect(decoded.shortcut(for: .previousDisplay) == nil)
        #expect(decoded.shortcut(for: .nextDisplay) == nil)

        let combos = decoded.assignments.map(\.combo)
        #expect(Set(combos).count == combos.count)
    }

    @Test func halvesWithNothingChosenLeaveTheArrowsToTheDisplayMoves() throws {
        // Nothing saved for the halves, which have no default.
        let json = #"{"maximize":{"combo":{"keyCode":3,"modifiers":10}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .maximize) == commandOptionF)
        #expect(decoded.shortcut(for: .topHalf) == nil)
        #expect(decoded.shortcut(for: .bottomHalf) == nil)
        #expect(decoded.shortcut(for: .previousDisplay) == controlCommandUp)
        #expect(decoded.shortcut(for: .nextDisplay) == controlCommandDown)
    }

    @Test func aHalfTheUserClearedStaysCleared() throws {
        let json = #"{"topHalf":{}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topHalf) == nil)
        #expect(decoded.shortcut(for: .previousDisplay) == controlCommandUp)
    }

    @Test func recordingADefaultForAnotherActionMovesIt() {
        var configuration = ShortcutConfiguration()
        let displaced = configuration.setShortcut(controlCommandUp, for: .topHalf)
        #expect(displaced == .previousDisplay)
        #expect(configuration.shortcut(for: .topHalf) == controlCommandUp)
        #expect(configuration.shortcut(for: .previousDisplay) == nil)

        let combos = configuration.assignments.map(\.combo)
        #expect(Set(combos).count == combos.count)
    }
}

@Suite struct ShortcutStoreTests {
    @Test func loadsDefaultsWhenNothingIsSaved() {
        #expect(ShortcutStore(storage: InMemoryShortcutStorage()).load() == ShortcutConfiguration())
    }

    @Test func savedShortcutsComeBack() {
        let storage = InMemoryShortcutStorage()

        var configuration = ShortcutConfiguration()
        configuration.setShortcut(commandOptionF, for: .toggleFullScreen)
        configuration.setShortcut(nil, for: .rightHalf)
        ShortcutStore(storage: storage).save(configuration)

        let loaded = ShortcutStore(storage: storage).load()
        #expect(loaded == configuration)
        #expect(loaded.shortcut(for: .toggleFullScreen) == commandOptionF)
        #expect(loaded.shortcut(for: .rightHalf) == nil)
    }

    @Test func unreadableDataFallsBackToDefaults() {
        let storage = InMemoryShortcutStorage()
        storage.setData(Data("not json".utf8), forKey: "shortcuts")
        #expect(ShortcutStore(storage: storage).load() == ShortcutConfiguration())
    }
}

@Suite struct KeyComboTests {
    @Test func modifierSymbolsUseMenuOrder() {
        let all: KeyCombo.Modifiers = [.command, .shift, .option, .control]
        #expect(all.symbols == "⌃⌥⇧⌘")
        #expect(KeyCombo.Modifiers([.command, .shift]).symbols == "⇧⌘")
        #expect(controlCommand.symbols == "⌃⌘")
        #expect(controlOption.symbols == "⌃⌥")
        #expect(KeyCombo.Modifiers().symbols == "")
    }

    @Test func globalShortcutsNeedARealModifier() {
        #expect(controlCommandReturn.isValidGlobalShortcut)
        #expect(commandReturn.isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: KeyCode.returnKey, modifiers: []).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: KeyCode.leftArrow, modifiers: [.shift]).isValidGlobalShortcut)
        // F5 on its own is fine: it types nothing.
        #expect(KeyCombo(keyCode: 96, modifiers: []).isValidGlobalShortcut)
    }

    @Test func specialKeyNames() {
        #expect(KeyCode.specialKeyName(for: KeyCode.returnKey) == "↩")
        #expect(KeyCode.specialKeyName(for: KeyCode.leftArrow) == "←")
        #expect(KeyCode.specialKeyName(for: KeyCode.rightArrow) == "→")
        #expect(KeyCode.specialKeyName(for: KeyCode.upArrow) == "↑")
        #expect(KeyCode.specialKeyName(for: KeyCode.downArrow) == "↓")
        #expect(KeyCode.specialKeyName(for: 122) == "F1")
        #expect(KeyCode.specialKeyName(for: 90) == "F20")
        #expect(KeyCode.specialKeyName(for: 0) == nil)
    }
}
