import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

// Every test here copies made-up content to a pasteboard of its own, with a name no one
// else has. None reads or writes the general pasteboard, the user's clipboard. The apps
// named as where a copy came from ship with macOS, and their names are given here, not
// looked up.

private let utf8 = "public.utf8-plain-text"
private let fileURL = "public.file-url"

private func picture(width: Int, height: Int, as type: NSBitmapImageRep.FileType) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    return try #require(bitmap.representation(using: type, properties: [:]))
}

@MainActor
private func keyDown(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
    )!
}

/// A recorder and a panel's model on a pasteboard of the test's own.
private final class Desk {
    let pasteboard = NSPasteboard.withUniqueName()
    var time = Date(timeIntervalSinceReferenceDate: 1_000)
    var frontApp: String?
    var log: [String] = []
    var steps: [String] = []
    var forgotten: [[ClipboardEntry.ID]] = []
    /// Work the recorder handed off and that has not been done yet.
    var holdsWork = false
    var heldWork: [() -> Void] = []
    /// The same for the model, which reads a picture for the preview that way.
    var holdsPictures = false
    var heldPictures: [() -> Void] = []
    var scrolled: [Int] = []
    var lookups = 0
    var iconLookups = 0
    private(set) var recorder: ClipboardRecorder!
    private(set) var model: ClipboardPanelModel!

    init(limits: ClipboardHistory.Limits = .init()) {
        var environment = ClipboardRecorder.Environment()
        environment.access = { _ in .allowed }
        environment.now = { [unowned self] in time }
        environment.frontApp = { [unowned self] in frontApp }
        environment.log = { [unowned self] in log.append($0) }
        environment.home = "/Users/sample"
        environment.inBackground = { [unowned self] work in
            if holdsWork {
                heldWork.append(work)
            } else {
                work()
            }
        }
        environment.onMain = { $0() }
        recorder = ClipboardRecorder(pasteboard: pasteboard, limits: limits, environment: environment)
        recorder.onForgotten = { [unowned self] in forgotten.append($0) }

        let details = ClipboardRowDetails()
        details.home = "/Users/sample"
        let apps = ["com.apple.Safari": "Safari", "com.apple.Notes": "Notes", "com.apple.Terminal": "Terminal"]
        details.lookUp = { [unowned self] identifier in
            lookups += 1
            return apps[identifier].map { ClipboardRowDetails.App(name: $0, icon: nil) }
        }
        details.iconOfFile = { [unowned self] _ in
            iconLookups += 1
            return NSImage(size: NSSize(width: 4, height: 4))
        }
        var panel = ClipboardPanelModel.Environment()
        panel.close = { [unowned self] in steps.append("close") }
        panel.pasteIntoFrontApp = { [unowned self] in steps.append("paste") }
        panel.canPaste = { true }
        panel.openPrivacySettings = {}
        panel.afterClosing = { _ in }
        panel.scrollPreview = { [unowned self] in scrolled.append($0) }
        panel.inBackground = { [unowned self] work in
            if holdsPictures {
                heldPictures.append(work)
            } else {
                work()
            }
        }
        panel.onMain = { $0() }
        model = ClipboardPanelModel(recorder: recorder, details: details, environment: panel)
    }

    deinit {
        pasteboard.releaseGlobally()
    }

    func look() {
        time += 1
        recorder.check()
    }

    func copy(_ text: String, in app: String? = nil) {
        frontApp = app
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        look()
    }

    func copy(item values: [String: Data], in app: String? = nil) {
        frontApp = app
        let item = NSPasteboardItem()
        for (type, data) in values {
            item.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        look()
    }

    func copy(files: [String], in app: String? = nil) {
        frontApp = app
        pasteboard.clearContents()
        pasteboard.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
        look()
    }

    func doHeldWork() {
        let work = heldWork
        heldWork = []
        work.forEach { $0() }
    }

    var entries: [ClipboardEntry] {
        recorder.history.entries
    }

    var texts: [String?] {
        entries.map(\.text)
    }

    var visible: [String?] {
        model.visible.map(\.text)
    }

    var selected: String? {
        model.selectedEntry?.text
    }

    func entry(_ text: String) -> ClipboardEntry {
        entries.first { $0.text == text }!
    }

    func type(_ text: String) {
        for character in text {
            model.perform(.type(String(character)))
        }
    }

    /// What is on the pasteboard now, by format. The pasteboard offers plain text in
    /// a second encoding by itself; that is left out.
    var onPasteboard: [String] {
        (pasteboard.pasteboardItems ?? []).flatMap { $0.types.map(\.rawValue) }
            .filter { $0 != "public.utf16-external-plain-text" }.sorted()
    }
}

// MARK: - Typing to filter

@MainActor
@Suite struct ClipboardFilterTests {
    private func desk() -> Desk {
        let desk = Desk()
        desk.copy("Lorem ipsum dolor\nsit amet, the HIDDEN second line", in: "com.apple.Notes")
        desk.copy(item: [
            utf8: Data("A made-up page".utf8),
            "public.url": Data("https://example.com/guides/setup".utf8),
            "public.url-name": Data("Linked Words".utf8),
        ], in: "com.apple.Safari")
        desk.copy(files: ["/Volumes/Sample/Folder/Quarterly Plan.pdf", "/Volumes/Sample/Folder/Budget.numbers"])
        desk.copy("git push --force-with-lease", in: "com.apple.Terminal")
        desk.copy("Crème brûlée recipe")
        desk.model.prepare()
        return desk
    }

    @Test func nothingTypedListsEverything() {
        let desk = desk()
        #expect(desk.model.visible.count == 5)
        #expect(desk.model.query.isEmpty)
        #expect(!desk.model.isFiltering)
        #expect(desk.selected == "Crème brûlée recipe")
    }

    /// What is typed narrows the list at once, and the first match is selected.
    @Test func typingNarrowsTheListAndSelectsTheFirstMatch() {
        let desk = desk()
        desk.type("git")
        #expect(desk.model.query == "git")
        #expect(desk.visible == ["git push --force-with-lease"])
        #expect(desk.selected == "git push --force-with-lease")
        desk.type(" lease")
        #expect(desk.visible == ["git push --force-with-lease"])
        desk.type("x")
        #expect(desk.model.visible.isEmpty)
        #expect(desk.model.selectedEntry == nil)
        // The list is still what the panel shows: a list with nothing in it.
        #expect(desk.model.content == .list)
    }

    /// The whole text is searched, not only the line the row shows.
    @Test func textIsFoundByAnyOfItsLines() {
        let desk = desk()
        desk.type("hidden")
        #expect(desk.model.visible.count == 1)
        #expect(desk.selected?.hasPrefix("Lorem ipsum") == true)
    }

    @Test func aLinkIsFoundByItsAddressAndItsName() {
        let desk = desk()
        desk.type("guides/setup")
        #expect(desk.visible == ["A made-up page"])
        desk.model.perform(.escape)
        desk.type("linked")
        #expect(desk.visible == ["A made-up page"])
    }

    @Test func filesAreFoundByTheirNames() {
        let desk = desk()
        desk.type("budget")
        #expect(desk.model.visible.map(\.kind) == [.files])
        desk.model.perform(.escape)
        // Not by the folder they are in.
        desk.type("folder")
        #expect(desk.model.visible.isEmpty)
    }

    @Test func entriesAreFoundByTheAppTheyCameFrom() {
        let desk = desk()
        desk.type("terminal")
        #expect(desk.visible == ["git push --force-with-lease"])
        desk.model.perform(.escape)
        desk.type("safari")
        #expect(desk.visible == ["A made-up page"])
        desk.model.perform(.escape)
        // Words can be for the app and for the text at once.
        desk.type("notes ipsum")
        #expect(desk.model.visible.count == 1)
    }

    @Test func caseAndAccentsDoNotMatterAndWordsCanComeInAnyOrder() {
        let desk = desk()
        desk.type("CREME brulee")
        #expect(desk.visible == ["Crème brûlée recipe"])
        desk.model.perform(.escape)
        desk.type("recipe crème")
        #expect(desk.visible == ["Crème brûlée recipe"])
    }

    /// Backspace takes the last character off what was typed. It never removes an
    /// entry while there is something typed.
    @Test func backspaceEditsWhatWasTypedAndRemovesNothing() {
        let desk = desk()
        desk.type("gitx")
        #expect(desk.model.visible.isEmpty)
        let event = keyDown(51)
        #expect(desk.model.command(for: event) == .deleteBackward)
        desk.model.perform(.deleteBackward)
        #expect(desk.model.query == "git")
        #expect(desk.visible == ["git push --force-with-lease"])
        #expect(desk.entries.count == 5)

        desk.model.perform(.deleteBackward)
        desk.model.perform(.deleteBackward)
        desk.model.perform(.deleteBackward)
        #expect(desk.model.query.isEmpty)
        #expect(desk.entries.count == 5)
        // With nothing typed, the same key removes the selected entry.
        #expect(desk.model.command(for: event) == .remove)
        // And taking off more than there is does nothing.
        desk.model.perform(.deleteBackward)
        #expect(desk.entries.count == 5)
    }

    /// Emptying what was typed brings the whole list back around the entry that was
    /// selected, so that something found by typing can be seen where it is.
    @Test func emptyingTheFilterKeepsWhatWasSelected() {
        let desk = desk()
        desk.type("hidden")
        let found = desk.model.selectedID
        desk.model.perform(.escape)
        #expect(desk.model.query.isEmpty)
        #expect(desk.model.visible.count == 5)
        #expect(desk.model.selectedID == found)
        #expect(desk.steps.isEmpty)
    }

    @Test func optionBackspaceTakesOffAWord() {
        let desk = desk()
        desk.type("git push lease")
        desk.model.perform(.deleteWordBackward)
        #expect(desk.model.query == "git push ")
        desk.model.perform(.deleteWordBackward)
        #expect(desk.model.query == "git ")
        desk.model.perform(.deleteWordBackward)
        desk.model.perform(.deleteWordBackward)
        #expect(desk.model.query.isEmpty)
    }

    /// Space is a character of what is typed once something is typed; before that it
    /// opens the preview.
    @Test func spaceTypesASpaceOnlyWhileFiltering() {
        let desk = desk()
        let space = keyDown(49, " ")
        #expect(desk.model.command(for: space) == .togglePreview)
        desk.type("git")
        #expect(desk.model.command(for: space) == .type(" "))
        desk.model.perform(.type(" "))
        #expect(desk.model.query == "git ")
        #expect(desk.model.preview == nil)
        // A filter does not begin with a space.
        desk.model.perform(.escape)
        desk.model.perform(.type(" "))
        #expect(desk.model.query.isEmpty)
    }

    @Test func theArrowsMoveThroughTheMatchesOnly() {
        let desk = desk()
        desk.type("s")
        let matches = desk.model.visible.map(\.id)
        #expect(matches.count == 4)
        #expect(desk.model.selectedID == matches.first)
        desk.model.perform(.move(.down))
        #expect(desk.model.selectedID == matches[1])
        desk.model.perform(.move(.last))
        #expect(desk.model.selectedID == matches.last)
        desk.model.perform(.move(.down))
        #expect(desk.model.selectedID == matches.last)
        desk.model.perform(.move(.first))
        desk.model.perform(.move(.up))
        #expect(desk.model.selectedID == matches.first)
    }

    /// ⌘⌫ removes the selected entry whatever is typed, and the match that takes its
    /// place is selected.
    @Test func removingWhileFilteringSelectsTheNextMatch() {
        let desk = desk()
        desk.type("s")
        let matches = desk.model.visible.map(\.id)
        #expect(matches.count == 4)
        #expect(desk.model.command(for: keyDown(51, "", [.command])) == .remove)
        desk.model.perform(.remove)
        #expect(desk.model.visible.map(\.id) == Array(matches.dropFirst()))
        #expect(desk.model.selectedID == matches[1])
        #expect(desk.model.query == "s")
        #expect(desk.entries.count == 4)
        desk.model.perform(.move(.last))
        desk.model.perform(.remove)
        #expect(desk.model.selectedID == matches[matches.count - 2])
    }

    @Test func returnPastesTheSelectedMatchAndNothingWhenThereIsNone() {
        let desk = desk()
        desk.type("zzz")
        desk.model.perform(.paste)
        desk.model.perform(.pastePlain)
        desk.model.perform(.copy)
        desk.model.perform(.remove)
        desk.model.perform(.togglePin)
        desk.model.perform(.togglePreview)
        #expect(desk.steps.isEmpty)
        #expect(desk.entries.count == 5)

        desk.model.perform(.escape)
        desk.type("git")
        desk.model.perform(.paste)
        #expect(desk.steps == ["close", "paste"])
        #expect(desk.pasteboard.string(forType: .string) == "git push --force-with-lease")
    }

    /// A copy that arrives while a filter is on joins the list if it matches, and the
    /// selection stays where it is.
    @Test func aNewCopyJoinsTheMatchesWithoutMovingTheSelection() {
        let desk = desk()
        desk.type("git")
        let selected = desk.model.selectedID
        desk.copy("git status")
        #expect(desk.visible == ["git status", "git push --force-with-lease"])
        #expect(desk.model.selectedID == selected)
        desk.copy("something else")
        #expect(desk.model.visible.count == 2)
    }

    @Test func whatIsTypedIsLetGoOfWhenThePanelClosesAndOpens() {
        let desk = desk()
        desk.type("git")
        desk.model.panelClosed()
        #expect(desk.model.query.isEmpty)
        #expect(desk.model.visible.count == 5)
        desk.type("lorem")
        desk.model.prepare()
        #expect(desk.model.query.isEmpty)
        #expect(desk.selected == "Crème brûlée recipe")
    }

    @Test func noMoreIsTypedThanAFilterNeeds() {
        let desk = desk()
        desk.model.perform(.type(String(repeating: "a", count: 500)))
        #expect(desk.model.query.count == ClipboardPanelModel.queryLimit)
    }

    /// The keys that type: letters, digits, signs, also with Shift or Option. The
    /// codes the arrow and function keys send are not characters.
    @Test func whatCountsAsTyping() {
        func command(_ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> ClipboardPanelModel.Command? {
            ClipboardPanelModel.command(for: keyDown(keyCode, characters, modifiers), isFiltering: true)
        }
        #expect(command(0, "a") == .type("a"))
        #expect(command(0, "A", [.shift]) == .type("A"))
        #expect(command(18, "1") == .type("1"))
        #expect(command(0, "å", [.option]) == .type("å"))
        #expect(command(47, ".") == .type("."))
        #expect(command(49, " ") == .type(" "))
        #expect(command(51, "\u{7F}") == .deleteBackward)
        #expect(command(51, "\u{7F}", [.option]) == .deleteWordBackward)
        #expect(command(51, "", [.command]) == .remove)
        #expect(command(48, "\t") == nil)
        #expect(command(123, "\u{F702}") == nil)
        #expect(command(11, "b", [.command]) == nil)
        // The panel's own shortcut, ⌃⌘V, is not typing and not the panel's: it must
        // reach the global shortcut, which closes the panel.
        #expect(command(9, "v", [.control, .command]) == nil)
        #expect(command(9, "v", [.control, .option]) == nil)
        #expect(command(0, "\u{01}", [.control]) == nil)
        #expect(command(0, "") == nil)
        #expect(ClipboardPanelModel.isPrintable("é"))
        #expect(!ClipboardPanelModel.isPrintable("\r"))
        #expect(!ClipboardPanelModel.isPrintable("\u{1B}"))
    }

    /// Escape leaves one thing at a time: the preview, then what was typed, then the panel.
    @Test func escapeGoesBackOneStepAtATime() {
        let desk = desk()
        desk.type("git")
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview != nil)

        desk.model.perform(.escape)
        #expect(desk.model.preview == nil)
        #expect(desk.model.query == "git")
        #expect(desk.steps.isEmpty)

        desk.model.perform(.escape)
        #expect(desk.model.query.isEmpty)
        #expect(desk.steps.isEmpty)

        desk.model.perform(.escape)
        #expect(desk.steps == ["close"])
    }
}

// MARK: - Selecting all

/// ⌘A selects all of what was typed, the way it selects the contents of a text field,
/// and all of the text the preview shows.
@MainActor
@Suite struct ClipboardSelectAllTests {
    private func desk() -> Desk {
        let desk = Desk()
        ["one", "two", "three", "four"].forEach { desk.copy($0) }
        desk.model.prepare()
        return desk
    }

    private let commandA: (UInt16, String, NSEvent.ModifierFlags) = (0, "a", [.command])

    @Test func commandAIsThePanelsInEveryState() {
        let event = keyDown(commandA.0, commandA.1, commandA.2)
        #expect(ClipboardPanelModel.command(for: event) == .selectAll)
        #expect(ClipboardPanelModel.command(for: event, isFiltering: true) == .selectAll)
        #expect(ClipboardPanelModel.command(for: event, isFiltering: true, isPreviewing: true) == .selectAll)
        #expect(ClipboardPanelModel.command(for: event, isFiltering: false, isPreviewing: true) == .selectAll)
        // "a" alone is typing, and with other modifiers it is nothing of the panel's.
        #expect(ClipboardPanelModel.command(for: keyDown(0, "a")) == .type("a"))
        #expect(ClipboardPanelModel.command(for: keyDown(0, "a", [.command, .shift])) == nil)
        // Also where there is no list.
        let empty = Desk()
        empty.model.prepare()
        #expect(empty.model.command(for: event) == .selectAll)
    }

    /// What was typed is selected and nothing else changes: not the filter, not the
    /// matches, not the selected row.
    @Test func commandASelectsAllOfWhatWasTyped() {
        let desk = desk()
        desk.type("o")
        let row = desk.model.selectedID
        #expect(!desk.model.queryIsSelected)
        desk.model.perform(.selectAll)
        #expect(desk.model.queryIsSelected)
        #expect(desk.model.query == "o")
        #expect(desk.visible == ["four", "two", "one"])
        #expect(desk.model.selectedID == row)
        // Again changes nothing.
        desk.model.perform(.selectAll)
        #expect(desk.model.queryIsSelected)
    }

    /// Backspace on a selected filter clears all of it, and removes no entry.
    @Test func backspaceClearsASelectedFilter() {
        for (code, modifiers) in [(UInt16(51), NSEvent.ModifierFlags()), (117, []), (51, [.option])] {
            let desk = desk()
            desk.type("tw")
            desk.model.perform(.selectAll)
            let command = try! #require(desk.model.command(for: keyDown(code, "", modifiers)))
            #expect(command == (modifiers.isEmpty ? .deleteBackward : .deleteWordBackward))
            desk.model.perform(command)
            #expect(desk.model.query.isEmpty)
            #expect(!desk.model.queryIsSelected)
            #expect(desk.model.visible.count == 4)
            #expect(desk.entries.count == 4)
            // The row that was selected still is.
            #expect(desk.selected == "two")
            // With nothing typed any more, the same key removes an entry again.
            #expect(desk.model.command(for: keyDown(51)) == .remove)
        }
    }

    /// A character typed over a selected filter takes its place.
    @Test func typingReplacesASelectedFilter() {
        let desk = desk()
        desk.type("two")
        desk.model.perform(.selectAll)
        desk.model.perform(.type("f"))
        #expect(desk.model.query == "f")
        #expect(!desk.model.queryIsSelected)
        #expect(desk.visible == ["four"])
        // Typing goes on from there.
        desk.type("ou")
        #expect(desk.model.query == "fou")

        // A space over a selection leaves nothing: a filter does not begin with one.
        desk.model.perform(.selectAll)
        #expect(desk.model.command(for: keyDown(49, " ")) == .type(" "))
        desk.model.perform(.type(" "))
        #expect(desk.model.query.isEmpty)
        #expect(desk.model.visible.count == 4)
    }

    @Test func escapeClearsASelectedFilterAsEver() {
        let desk = desk()
        desk.type("two")
        desk.model.perform(.selectAll)
        desk.model.perform(.escape)
        #expect(desk.model.query.isEmpty)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.steps.isEmpty)
        desk.model.perform(.escape)
        #expect(desk.steps == ["close"])
    }

    /// The keys that move through the rows let go of the selection and move.
    @Test(arguments: [ClipboardPanelModel.Move.up, .down, .first, .last])
    func movingThroughTheRowsLetsGoOfTheSelection(_ move: ClipboardPanelModel.Move) {
        let desk = desk()
        desk.type("o")
        desk.model.perform(.move(.down))
        #expect(desk.selected == "two")
        desk.model.perform(.selectAll)
        desk.model.perform(.move(move))
        #expect(!desk.model.queryIsSelected)
        #expect(desk.model.query == "o")
        let expected = [ClipboardPanelModel.Move.up: "four", .down: "one", .first: "four", .last: "one"]
        #expect(desk.selected == expected[move])
        // What is typed next is added to the filter, not put in its place.
        desk.type("n")
        #expect(desk.model.query == "on")
    }

    /// Every other key of the panel lets go of the selection too and does what it does.
    @Test func otherKeysLetGoOfTheSelection() {
        let desk = desk()
        desk.type("o")
        desk.model.perform(.selectAll)
        desk.model.perform(.togglePin)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.entry("four").isPinned)
        #expect(desk.model.query == "o")

        desk.model.perform(.selectAll)
        desk.model.perform(.togglePreview)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.model.preview != nil)
        desk.model.perform(.togglePreview)

        desk.model.perform(.selectAll)
        desk.model.perform(.remove)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.entries.count == 3)
        #expect(desk.model.query == "o")

        // From the mouse as from the keys.
        desk.model.perform(.selectAll)
        desk.model.togglePin(desk.entry("two"))
        #expect(!desk.model.queryIsSelected)
        desk.model.perform(.selectAll)
        desk.model.show(desk.entry("two"))
        #expect(!desk.model.queryIsSelected)
    }

    /// With nothing typed there is nothing to select. The key is used all the same.
    @Test func withNothingTypedCommandASelectsNothing() {
        let desk = desk()
        let row = desk.model.selectedID
        desk.model.perform(.selectAll)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.model.query.isEmpty)
        #expect(desk.model.selectedID == row)
        #expect(desk.model.preview == nil)
        #expect(desk.steps.isEmpty)
        // Nor where there is no list.
        let empty = Desk()
        empty.model.prepare()
        empty.model.perform(.selectAll)
        #expect(!empty.model.queryIsSelected)
        // Nor when nothing matches what was typed: what was typed is still selected.
        desk.type("zzz")
        desk.model.perform(.selectAll)
        #expect(desk.model.queryIsSelected)
    }

    /// Nothing of this puts what was typed on a clipboard, and ⌘C copies the selected
    /// entry as it always does.
    @Test func whatWasTypedNeverGoesOnTheClipboard() {
        let desk = desk()
        let count = desk.pasteboard.changeCount
        desk.type("tw")
        desk.model.perform(.selectAll)
        desk.model.perform(.type("o"))
        desk.model.perform(.selectAll)
        desk.model.perform(.deleteBackward)
        desk.type("thr")
        desk.model.perform(.selectAll)
        #expect(desk.pasteboard.changeCount == count)
        #expect(desk.pasteboard.string(forType: .string) == "four")

        desk.model.perform(.copy)
        #expect(desk.pasteboard.string(forType: .string) == "three")
        #expect(desk.steps == ["close"])
        #expect(!desk.log.contains { $0.contains("thr") || $0.contains("tw") })
    }

    @Test func theSelectionDoesNotOutlastThePanel() {
        let desk = desk()
        desk.type("o")
        desk.model.perform(.selectAll)
        desk.model.panelClosed()
        #expect(!desk.model.queryIsSelected)
        desk.type("o")
        desk.model.perform(.selectAll)
        desk.model.prepare()
        #expect(!desk.model.queryIsSelected)
        #expect(desk.model.query.isEmpty)
    }

    /// In the preview of a text, ⌘A selects all of the text shown. What was typed is
    /// left alone, selected or not.
    @Test func inThePreviewOfATextCommandASelectsItsText() {
        let desk = desk()
        desk.type("o")
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.textIsSelected == false)
        desk.model.perform(.selectAll)
        #expect(desk.model.preview?.textIsSelected == true)
        #expect(!desk.model.queryIsSelected)
        #expect(desk.model.query == "o")

        // Scrolling keeps it; showing another entry starts without it.
        desk.model.perform(.scrollPreview(1))
        #expect(desk.model.preview?.textIsSelected == true)
        desk.model.perform(.move(.down))
        #expect(desk.model.preview?.textIsSelected == false)
        desk.model.perform(.selectAll)
        // ⌘C copies the entry, which is the text shown.
        desk.model.perform(.copy)
        #expect(desk.pasteboard.string(forType: .string) == "two")
    }

    /// Space closes the preview and what was selected in it goes with it.
    @Test func closingThePreviewLetsGoOfItsSelection() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        desk.model.perform(.selectAll)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview == nil)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.textIsSelected == false)
        desk.model.perform(.selectAll)
        desk.model.perform(.escape)
        #expect(desk.model.preview == nil)
        #expect(desk.steps.isEmpty)
    }

    /// A picture, files and a colour have no text to select: ⌘A does nothing there.
    @Test func inOtherPreviewsCommandADoesNothing() throws {
        let desk = Desk()
        desk.copy("#FF9F0A")
        desk.copy(files: ["/Volumes/Sample/One.txt"])
        desk.copy(item: ["public.png": try picture(width: 30, height: 20, as: .png)])
        desk.model.prepare()
        for _ in 0..<3 {
            desk.model.perform(.togglePreview)
            desk.model.perform(.selectAll)
            #expect(desk.model.preview != nil)
            #expect(desk.model.preview?.textIsSelected == false)
            #expect(!desk.model.queryIsSelected)
            desk.model.perform(.togglePreview)
            desk.model.perform(.move(.down))
        }
    }

    /// The text view shows the selection as the system colours selected text.
    @Test func theSelectedTextOfThePreviewIsColouredAsSelected() throws {
        let storage = NSTextStorage(string: "made-up\ntext")
        ClipboardPreviewText.show(selection: true, in: storage)
        var range = NSRange()
        let colour = storage.attribute(.backgroundColor, at: 0, effectiveRange: &range) as? NSColor
        #expect(colour == NSColor.selectedTextBackgroundColor)
        #expect(range == NSRange(location: 0, length: storage.length))
        ClipboardPreviewText.show(selection: false, in: storage)
        #expect(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
        // Nothing to colour in an empty text.
        ClipboardPreviewText.show(selection: true, in: NSTextStorage())

        // The same through the view, in a window that is never shown.
        let scroller = ClipboardPreviewScroller()
        let view = NSHostingView(rootView: ClipboardPreviewText(text: "made-up text", isCode: false, isSelected: true, scroller: scroller).frame(width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let shown = try #require(scroller.scrollView?.documentView as? NSTextView)
        #expect(shown.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor.selectedTextBackgroundColor)
        // Nothing in it can be selected by hand, and it does not take the keyboard.
        #expect(!shown.isSelectable)
        #expect(!shown.acceptsFirstResponder)
    }

    /// Space closes a preview that is open over a filter, and leaves the filter and
    /// the selected row as they were.
    @Test func spaceClosesAPreviewOverAFilterWithoutTypingASpace() {
        let desk = desk()
        desk.type("o")
        desk.model.perform(.move(.down))
        desk.model.perform(.togglePreview)
        let space = keyDown(49, " ")
        #expect(desk.model.command(for: space) == .togglePreview)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview == nil)
        #expect(desk.model.query == "o")
        #expect(desk.selected == "two")
        // With the preview closed, Space is a character of the filter again.
        #expect(desk.model.command(for: space) == .type(" "))
    }
}

/// How ⌘A reaches the panel. A key held with ⌘ goes to the key window's
/// `performKeyEquivalent` before anything else; the panel answers there while it holds
/// the keyboard, uses the key if it has a use for it, and passes it on to nothing
/// either way: not to Cutter's menu, and not to a view that would beep.
@MainActor
@Suite struct ClipboardPanelKeyRoutingTests {
    private func open(_ desk: Desk) -> (ClipboardPanelController, KeyPanel) {
        var environment = ClipboardPaster.Environment()
        environment.frontApp = { nil }
        environment.log = { _ in }
        let controller = ClipboardPanelController(recorder: desk.recorder, paster: ClipboardPaster(environment: environment))
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        controller.model.environment.canPaste = { true }
        controller.model.details.lookUp = { _ in nil }
        controller.toggle()
        // The panel as it is built for the screen, not shown, told that it has the keyboard.
        let panel = controller.makePanel()
        panel.holdsKeyboardOverride = true
        return (controller, panel)
    }

    @Test func commandAReachesThePanelAsAKeyEquivalentAndIsUsed() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        let (controller, panel) = open(desk)
        #expect(controller.handleKey(keyDown(31, "o")))

        #expect(panel.performKeyEquivalent(with: keyDown(0, "a", [.command])))
        #expect(controller.model.queryIsSelected)
        // Then Backspace, which is no key equivalent and arrives as a key press.
        panel.sendEvent(keyDown(51))
        #expect(controller.model.query.isEmpty)
        #expect(desk.entries.count == 2)
    }

    /// With nothing to select, the panel takes ⌘A all the same: it goes no further.
    @Test func commandAGoesNoFurtherWhenThereIsNothingToSelect() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        let (controller, panel) = open(desk)
        #expect(controller.handleKey(keyDown(0, "a", [.command])))
        #expect(panel.performKeyEquivalent(with: keyDown(0, "a", [.command])))
        #expect(!controller.model.queryIsSelected)
        #expect(controller.isOpen)

        // In the preview, of a text and after it has closed again.
        #expect(controller.handleKey(keyDown(49, " ")))
        #expect(panel.performKeyEquivalent(with: keyDown(0, "a", [.command])))
        #expect(controller.model.preview?.textIsSelected == true)

        // With an empty history.
        let empty = Desk()
        let (emptyController, emptyPanel) = open(empty)
        #expect(emptyController.model.content == .empty)
        #expect(emptyPanel.performKeyEquivalent(with: keyDown(0, "a", [.command])))
        #expect(emptyController.handleKey(keyDown(0, "a", [.command])))
    }

    /// A panel that does not hold the keyboard leaves ⌘A to whoever does.
    @Test func aPanelWithoutTheKeyboardLeavesCommandAAlone() {
        let desk = Desk()
        desk.copy("one")
        let (controller, panel) = open(desk)
        #expect(controller.handleKey(keyDown(31, "o")))
        panel.holdsKeyboardOverride = false
        #expect(!panel.performKeyEquivalent(with: keyDown(0, "a", [.command])))
        #expect(!controller.model.queryIsSelected)
    }
}

// MARK: - Pasting as plain text, and by number

@MainActor
@Suite struct ClipboardPlainPasteTests {
    private let rich: [String: Data] = [
        utf8: Data("made-up words".utf8),
        "public.rtf": Data("{\\rtf1\\ansi made-up words}".utf8),
        "public.html": Data("<b>made-up words</b>".utf8),
    ]

    @Test func returnPastesWithTheFormattingAndShiftReturnWithout() {
        let desk = Desk()
        desk.copy(item: rich)
        desk.copy("another")
        desk.model.prepare()
        desk.model.perform(.move(.down))

        desk.model.perform(.paste)
        #expect(desk.onPasteboard == ["public.html", "public.rtf", utf8])
        #expect(desk.steps == ["close", "paste"])

        desk.model.prepare()
        #expect(desk.selected == "made-up words")
        #expect(desk.model.command(for: keyDown(36, "\r", [.shift])) == .pastePlain)
        desk.model.perform(.pastePlain)
        #expect(desk.onPasteboard == [utf8])
        #expect(desk.pasteboard.string(forType: .string) == "made-up words")
        #expect(desk.steps == ["close", "paste", "close", "paste"])
    }

    /// The entry in the history keeps its formatting, and what Cutter put on the
    /// clipboard is not taken for a new copy.
    @Test func theEntryItselfIsLeftAsItWas() {
        let desk = Desk()
        desk.copy(item: rich)
        desk.copy("another")
        desk.model.prepare()
        desk.model.pastePlain(desk.entry("made-up words"))
        desk.look()
        #expect(desk.entries.count == 2)
        // Used again, it is at the top.
        #expect(desk.texts == ["made-up words", "another"])
        #expect(desk.entries[0].items[0].map(\.type).sorted() == ["public.html", "public.rtf", utf8])
    }

    /// Copied files as plain text are their paths, one to a line.
    @Test func copiedFilesGoAsTheirPaths() {
        let desk = Desk()
        desk.copy(files: ["/Volumes/Sample/One.txt", "/Volumes/Sample/Two words.pdf"])
        desk.model.prepare()
        desk.model.perform(.pastePlain)
        #expect(desk.onPasteboard == [utf8])
        #expect(desk.pasteboard.string(forType: .string) == "/Volumes/Sample/One.txt\n/Volumes/Sample/Two words.pdf")
        // The entry is still the files.
        #expect(desk.entries.first?.kind == .files)
    }

    /// A picture has no text. It is pasted as the picture it is.
    @Test func aPictureIsPastedAsItIs() throws {
        let desk = Desk()
        let png = try picture(width: 30, height: 20, as: .png)
        desk.copy(item: ["public.png": png])
        desk.model.prepare()
        desk.model.perform(.pastePlain)
        #expect(desk.onPasteboard == ["public.png"])
        #expect(desk.pasteboard.data(forType: .png) == png)
        #expect(desk.steps == ["close", "paste"])
        #expect(!desk.recorder.putPlainText(desk.entries[0]))
    }

    @Test func commandAndADigitPastesThatRowOfTheListAsItStands() {
        let desk = Desk()
        ["one", "two", "three", "four"].forEach { desk.copy($0) }
        desk.model.prepare()
        #expect(desk.visible == ["four", "three", "two", "one"])

        desk.model.perform(.pasteRow(3))
        #expect(desk.pasteboard.string(forType: .string) == "two")
        #expect(desk.steps == ["close", "paste"])

        // With a filter on, the numbers are those of the matches.
        desk.model.prepare()
        desk.type("o")
        #expect(desk.visible == ["two", "four", "one"])
        desk.model.perform(.pasteRow(2))
        #expect(desk.pasteboard.string(forType: .string) == "four")

        // A number with no row does nothing.
        desk.model.prepare()
        desk.model.perform(.pasteRow(5))
        desk.model.perform(.pasteRow(0))
        #expect(desk.steps.count == 4)
    }

    /// The rows show no numbers; the keys count from the first row all the same, as
    /// far as the ninth.
    @Test func theFirstNineRowsArePastedByTheirNumber() {
        let desk = Desk()
        (1...12).forEach { desk.copy("copy \($0)") }
        desk.model.prepare()
        #expect(ClipboardPanelModel.numberedRows == 9)
        // There is no tenth.
        desk.model.perform(.pasteRow(10))
        #expect(desk.steps.isEmpty)
        desk.model.perform(.pasteRow(9))
        #expect(desk.pasteboard.string(forType: .string) == "copy 4")
        #expect(desk.steps == ["close", "paste"])

        // With a filter on, the keys count the matches: four of them here.
        desk.model.prepare()
        desk.type("copy 1")
        #expect(desk.visible == ["copy 12", "copy 11", "copy 10", "copy 1"])
        desk.model.perform(.pasteRow(9))
        desk.model.perform(.pasteRow(5))
        #expect(desk.steps.count == 2)
        desk.model.perform(.pasteRow(4))
        #expect(desk.pasteboard.string(forType: .string) == "copy 1")
    }

    /// The digit keys are known by where they are, since some layouts need Shift to
    /// type a digit there.
    @Test func theDigitKeysAreKnownByTheirPlaceOnTheKeyboard() {
        let codes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (index, code) in codes.enumerated() {
            #expect(ClipboardPanelModel.command(for: keyDown(code, "&", [.command])) == .pasteRow(index + 1))
        }
        // 0 is not one of them, and a digit alone is typing.
        #expect(ClipboardPanelModel.command(for: keyDown(29, "0", [.command])) == nil)
        #expect(ClipboardPanelModel.command(for: keyDown(18, "1")) == .type("1"))
    }
}

// MARK: - Pins

@MainActor
@Suite struct ClipboardPinningTests {
    private func desk() -> Desk {
        let desk = Desk()
        ["one", "two", "three", "four"].forEach { desk.copy($0) }
        desk.model.prepare()
        return desk
    }

    @Test func commandPPinsTheSelectedEntryAndPinsItAgainToLetGo() {
        let desk = desk()
        #expect(desk.model.command(for: keyDown(35, "p", [.command])) == .togglePin)
        desk.model.perform(.move(.down))
        desk.model.perform(.togglePin)
        #expect(desk.texts == ["three", "four", "two", "one"])
        #expect(desk.entries[0].isPinned)
        // The entry stays selected where it went.
        #expect(desk.selected == "three")
        #expect(desk.model.selectedIndex == 0)

        desk.model.perform(.togglePin)
        #expect(desk.texts == ["four", "three", "two", "one"])
        #expect(desk.entries.map(\.isPinned) == [false, false, false, false])
        #expect(desk.selected == "three")
    }

    /// Opening the panel selects the newest copy, which is below the pins: Return
    /// right after opening pastes what was copied last, pins or not.
    @Test func thePanelOpensOnTheNewestCopyBelowThePins() {
        let desk = desk()
        desk.recorder.togglePin(desk.entry("one").id)
        desk.recorder.togglePin(desk.entry("two").id)
        desk.model.prepare()
        #expect(desk.visible == ["one", "two", "four", "three"])
        #expect(desk.selected == "four")
        // The pins are a key away, and have the first numbers.
        desk.model.perform(.move(.up))
        #expect(desk.selected == "two")
        desk.model.perform(.pasteRow(1))
        #expect(desk.pasteboard.string(forType: .string) == "one")
        // Pasted, a pinned entry is where it was.
        #expect(desk.texts == ["one", "two", "four", "three"])
    }

    @Test func whenEverythingIsPinnedThePanelOpensOnTheFirst() {
        let desk = desk()
        desk.entries.forEach { desk.recorder.togglePin($0.id) }
        desk.model.prepare()
        #expect(desk.model.selectedIndex == 0)
    }

    /// Clear History forgets what is not pinned, and only that.
    @Test func clearingKeepsThePins() {
        let desk = desk()
        desk.recorder.togglePin(desk.entry("two").id)
        desk.model.prepare()
        #expect(desk.model.command(for: keyDown(51, "", [.command, .shift])) == .clear)
        desk.model.perform(.clear)
        #expect(desk.texts == ["two"])
        #expect(desk.model.content == .list)
        #expect(desk.selected == "two")
        #expect(desk.forgotten.last?.count == 3)

        // With only pins left there is nothing more to clear.
        desk.model.perform(.clear)
        #expect(desk.texts == ["two"])
        // Removing takes a pinned entry out.
        desk.model.perform(.remove)
        #expect(desk.entries.isEmpty)
        #expect(desk.model.content == .empty)
    }

    @Test func theLogCountsPinsAndSaysNothingOfThem() {
        let desk = desk()
        desk.log = []
        desk.recorder.togglePin(desk.entry("two").id)
        desk.recorder.clear()
        desk.recorder.togglePin(desk.entry("two").id)
        #expect(desk.log == [
            "one entry pinned; 1 pinned",
            "cleared, 3 removed, 1 pinned kept",
            "one entry no longer pinned; 0 pinned",
        ])
    }

    @Test func aPinThatWouldPassTheLimitsIsRefused() {
        let desk = Desk(limits: .init(entries: 2))
        ["one", "two"].forEach { desk.copy($0) }
        desk.entries.forEach { desk.recorder.togglePin($0.id) }
        desk.copy("three")
        #expect(desk.recorder.togglePin(desk.entry("three").id) == .tooMany)
        #expect(desk.log.last == "not pinned: the pinned entries would be over the history's limits")
        #expect(desk.entries.map(\.isPinned) == [true, true, false])
    }
}

// MARK: - The preview

@MainActor
@Suite struct ClipboardPreviewTests {
    private func content(_ preview: ClipboardPreview?) -> ClipboardPreview.Content? {
        preview?.content
    }

    @Test func spaceShowsTheSelectedEntryInFullAndSpaceOrEscapeEndsIt() {
        let desk = Desk()
        desk.copy("first line\nsecond line\nthird line", in: "com.apple.Notes")
        desk.model.prepare()
        #expect(desk.model.command(for: keyDown(49, " ")) == .togglePreview)
        desk.model.perform(.togglePreview)
        let preview = desk.model.preview
        #expect(preview?.id == desk.entries[0].id)
        #expect(preview?.title == "first line")
        #expect(preview?.kind == "Text, 3 lines · Notes")
        #expect(content(preview) == .text("first line\nsecond line\nthird line", isCode: false, note: nil))

        desk.model.perform(.togglePreview)
        #expect(desk.model.preview == nil)
        desk.model.perform(.togglePreview)
        desk.model.perform(.escape)
        #expect(desk.model.preview == nil)
        #expect(desk.steps.isEmpty)
    }

    @Test func codeIsShownInATypefaceOfOneWidth() {
        let desk = Desk()
        desk.copy("{\n    func greet() -> String {\n        return \"made-up\"\n    }\n}")
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        guard case .text(_, let isCode, _) = desk.model.preview?.content else {
            Issue.record("not text")
            return
        }
        #expect(isCode)
        #expect(ClipboardPreviewText.font(isCode: true).isFixedPitch)
        #expect(!ClipboardPreviewText.font(isCode: false).isFixedPitch)
    }

    /// A very long text is shown from its beginning, and says that it goes on.
    @Test func aVeryLongTextIsShownFromItsBeginning() {
        let desk = Desk()
        let line = String(repeating: "made-up words ", count: 10) + "\n"
        desk.copy(String(repeating: line, count: 9_000))
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        guard case .text(let shown, _, let note) = desk.model.preview?.content else {
            Issue.record("not text")
            return
        }
        #expect(shown.utf8.count == ClipboardPreview.textBytes)
        #expect(note == "The first 976.6 KB of 1.2 MB is shown.")
    }

    @Test func aLinkCopiedByItsNameShowsItsAddressToo() {
        let desk = Desk()
        desk.copy(item: [utf8: Data("A made-up page".utf8), "public.url": Data("https://example.com/guides/setup".utf8)])
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .text("A made-up page\n\nhttps://example.com/guides/setup", isCode: false, note: nil))
    }

    @Test func aColourIsShownAsTheColour() {
        let desk = Desk()
        desk.copy("#ff9f0a")
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        guard case .color(let color, let written) = desk.model.preview?.content else {
            Issue.record("not a colour")
            return
        }
        #expect(written == "#FF9F0A")
        #expect(abs(color.red - 1) < 0.001)
    }

    @Test func filesAreListedWithTheirPaths() {
        let desk = Desk()
        desk.copy(files: ["/Volumes/Sample/One.txt", "/Volumes/Sample/Two words.pdf"])
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .files(["/Volumes/Sample/One.txt", "/Volumes/Sample/Two words.pdf"]))
        #expect(desk.model.preview?.needsPicture == false)
        #expect(ClipboardPreview.shown("/Users/sample/Desktop/One.txt", home: "/Users/sample") == "~/Desktop/One.txt")
        #expect(ClipboardPreview.shown("/Users/sample", home: "/Users/sample") == "~")
        #expect(ClipboardPreview.shown("/Volumes/Sample/One.txt", home: "/Users/sample") == "/Volumes/Sample/One.txt")
    }

    /// A picture is read at a size that fills the panel, off the main thread; the
    /// preview is there at once and the picture follows.
    @Test func aPictureFollowsOnceItHasBeenRead() throws {
        let desk = Desk()
        desk.copy(item: ["public.png": try picture(width: 300, height: 200, as: .png)])
        desk.model.prepare()
        desk.holdsPictures = true
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .picture)
        #expect(desk.model.preview?.kind == "300 × 200 pixels")
        #expect(desk.model.preview?.picture == nil)
        #expect(desk.heldPictures.count == 1)

        desk.heldPictures.removeFirst()()
        let shown = try #require(desk.model.preview?.picture)
        #expect(shown.size.width == 300)
    }

    /// A picture that arrives after the preview has moved on is not shown.
    @Test func aPictureReadTooLateIsNotShown() throws {
        let desk = Desk()
        desk.copy(item: ["public.png": try picture(width: 300, height: 200, as: .png)])
        desk.copy("made-up text")
        desk.model.prepare()
        desk.model.perform(.move(.down))
        desk.holdsPictures = true
        desk.model.perform(.togglePreview)
        desk.model.perform(.move(.up))
        #expect(content(desk.model.preview) == .text("made-up text", isCode: false, note: nil))
        desk.heldPictures.removeFirst()()
        #expect(desk.model.preview?.picture == nil)

        // Nor after the preview has closed.
        desk.model.perform(.move(.down))
        desk.model.perform(.togglePreview)
        desk.heldPictures.forEach { $0() }
        #expect(desk.model.preview == nil)
    }

    @Test func aLargePictureIsScaledToWhatThePanelShows() throws {
        let big = try picture(width: 3_000, height: 1_000, as: .png)
        let shown = try #require(ClipboardPreview.picture(of: big))
        #expect(Int(shown.size.width) == ClipboardPreview.pictureSide)
        #expect(ClipboardPreview.picture(of: Data("not a picture".utf8)) == nil)
    }

    /// The preview shows the selected entry: the arrows move both.
    @Test func thePreviewFollowsTheSelection() {
        let desk = Desk()
        ["one", "two", "three"].forEach { desk.copy($0) }
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .text("three", isCode: false, note: nil))
        desk.model.perform(.move(.down))
        #expect(content(desk.model.preview) == .text("two", isCode: false, note: nil))
        desk.model.perform(.move(.last))
        #expect(content(desk.model.preview) == .text("one", isCode: false, note: nil))
    }

    @Test func removingThePreviewedEntryShowsTheNextAndTheLastEndsIt() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        desk.model.perform(.remove)
        #expect(content(desk.model.preview) == .text("one", isCode: false, note: nil))
        desk.model.perform(.remove)
        #expect(desk.model.preview == nil)
        #expect(desk.entries.isEmpty)
    }

    @Test func clearingEndsThePreviewOfWhatWasCleared() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        desk.recorder.togglePin(desk.entry("one").id)
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .text("two", isCode: false, note: nil))
        desk.model.perform(.clear)
        // The one entry left is the selected one, and the preview shows it.
        #expect(content(desk.model.preview) == .text("one", isCode: false, note: nil))
    }

    /// Typing ends the preview and filters; ⌘Y previews while a filter is on, where
    /// Space is a character.
    @Test func typingEndsThePreviewAndCommandYPreviewsWhileFiltering() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        desk.type("on")
        #expect(desk.model.preview == nil)
        #expect(desk.visible == ["one"])
        #expect(ClipboardPanelModel.command(for: keyDown(16, "y", [.command]), isFiltering: true) == .togglePreview)
        desk.model.perform(.togglePreview)
        #expect(content(desk.model.preview) == .text("one", isCode: false, note: nil))
    }

    @Test func returnPastesWhatIsPreviewedAndClosingLetsGoOfIt() {
        let desk = Desk()
        ["one", "two"].forEach { desk.copy($0) }
        desk.model.prepare()
        desk.model.perform(.move(.down))
        desk.model.perform(.togglePreview)
        desk.model.perform(.paste)
        #expect(desk.pasteboard.string(forType: .string) == "one")
        desk.model.panelClosed()
        #expect(desk.model.preview == nil)
        desk.model.perform(.togglePreview)
        desk.model.prepare()
        #expect(desk.model.preview == nil)
    }

    /// Page Up and Page Down scroll what the preview shows, and mean nothing without it.
    @Test func thePageKeysScrollThePreview() {
        let desk = Desk()
        desk.copy("one")
        desk.model.prepare()
        #expect(desk.model.command(for: keyDown(121)) == nil)
        desk.model.perform(.scrollPreview(1))
        #expect(desk.scrolled.isEmpty)
        desk.model.perform(.togglePreview)
        #expect(desk.model.command(for: keyDown(121)) == .scrollPreview(1))
        #expect(desk.model.command(for: keyDown(116)) == .scrollPreview(-1))
        desk.model.perform(.scrollPreview(1))
        desk.model.perform(.scrollPreview(-1))
        #expect(desk.scrolled == [1, -1])
    }

    @Test func aPageIsMostOfWhatShowsAndStopsAtEitherEnd() {
        #expect(ClipboardPreviewScroller.offset(from: 0, pages: 1, pageHeight: 400, contentHeight: 2_000) == 360)
        #expect(ClipboardPreviewScroller.offset(from: 360, pages: -1, pageHeight: 400, contentHeight: 2_000) == 0)
        #expect(ClipboardPreviewScroller.offset(from: 1_500, pages: 1, pageHeight: 400, contentHeight: 2_000) == 1_600)
        #expect(ClipboardPreviewScroller.offset(from: 100, pages: -1, pageHeight: 400, contentHeight: 2_000) == 0)
        // What fits needs no scrolling.
        #expect(ClipboardPreviewScroller.offset(from: 0, pages: 1, pageHeight: 400, contentHeight: 300) == 0)
        // Without a view to scroll, nothing happens.
        ClipboardPreviewScroller().scroll(pages: 1)
    }

    /// The text view scrolls by pages when told to, in a window that is never shown.
    @Test func theTextOfThePreviewScrollsByPages() throws {
        let scroller = ClipboardPreviewScroller()
        let text = (1...400).map { "made-up line \($0)" }.joined(separator: "\n")
        let view = NSHostingView(rootView: ClipboardPreviewText(text: text, isCode: true, scroller: scroller).frame(width: 500, height: 300))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let scrollView = try #require(scroller.scrollView)
        let shown = try #require(scrollView.documentView as? NSTextView)
        #expect(shown.string == text)
        #expect(!shown.isEditable)
        #expect(scrollView.contentView.bounds.origin.y == 0)
        scroller.scroll(pages: 1)
        #expect(scrollView.contentView.bounds.origin.y > 200)
        scroller.scroll(pages: -3)
        #expect(scrollView.contentView.bounds.origin.y == 0)
    }

    @Test func theCountSaysHowManyOfHowManyWhileFiltering() {
        #expect(ClipboardHistoryView.countLabel(shown: 3, of: 10) == "3 of 10")
        #expect(ClipboardHistoryView.countLabel(shown: 10, of: 10) == "10 items")
        #expect(ClipboardHistoryView.countLabel(shown: 1, of: 1) == "1 item")
    }
}

// MARK: - What is kept of a copy

@MainActor
@Suite struct ClipboardPictureCopiesTests {
    /// A screenshot copied in Cutter's screenshots panel is on the clipboard as a
    /// file and as a picture. Both are kept, so that it pastes again as either.
    @Test func aPictureFileCopiedWithItsPictureKeepsBoth() throws {
        let desk = Desk()
        let png = try picture(width: 60, height: 40, as: .png)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Sample.png")
        try png.write(to: file)

        // The way the screenshots panel copies, to the test's own pasteboard.
        ScreenshotClipboard.copy(file, to: desk.pasteboard)
        desk.look()

        let entry = try #require(desk.entries.first)
        #expect(entry.kind == .files)
        #expect(entry.fileURLs.map(\.lastPathComponent) == ["Sample.png"])
        #expect(entry.items[0].map(\.type) == [fileURL, "public.png"])
        #expect(entry.image?.data == png)

        // Put back, it offers the file and the picture again.
        desk.copy("something else")
        desk.model.prepare()
        desk.model.paste(entry)
        #expect(desk.onPasteboard == [fileURL, "public.png"])
        #expect(desk.pasteboard.data(forType: .png) == png)
        // In the list it is the file it is.
        #expect(desk.model.details.row(for: entry).summary.flavor == .files)
        #expect(desk.model.details.row(for: entry).title == "Sample.png")
    }

    /// The picture that comes as a TIFF is made smaller like any other.
    @Test func aFileWithATIFFKeepsThePictureAsAPNG() throws {
        let desk = Desk()
        let tiff = try picture(width: 200, height: 120, as: .tiff)
        desk.copy(item: [fileURL: URL(fileURLWithPath: "/Volumes/Sample/Sample.tiff").dataRepresentation, "public.tiff": tiff])
        let entry = try #require(desk.entries.first)
        #expect(entry.kind == .files)
        #expect(entry.items[0].map(\.type) == [fileURL, "public.png"])
        #expect(entry.byteCount < tiff.count)
    }

    /// Beside a file that is not a picture, a picture on the clipboard is the file's
    /// icon or the like. It is not read at all.
    @Test func aPictureBesideAFileThatIsNoPictureIsNotRead() throws {
        final class Provider: NSObject, NSPasteboardItemDataProvider {
            var values: [String: Data] = [:]
            var requests: [String] = []
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
                requests.append(type.rawValue)
                if let data = values[type.rawValue] {
                    item.setData(data, forType: type)
                }
            }
        }
        for (name, kept) in [("Notes.txt", [fileURL]), ("Plan.pdf", [fileURL]), ("No extension", [fileURL]), ("Sample.JPG", [fileURL, "public.png"])] {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let provider = Provider()
            provider.values = [
                fileURL: URL(fileURLWithPath: "/Volumes/Sample/\(name)").dataRepresentation,
                "public.png": try picture(width: 10, height: 10, as: .png),
            ]
            let item = NSPasteboardItem()
            item.setDataProvider(provider, forTypes: [.fileURL, .png])
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            guard case .entry(let entry) = ClipboardReader.read(pasteboard, at: Date()) else {
                Issue.record("nothing read")
                continue
            }
            #expect(entry.kind == .files)
            #expect(entry.items[0].map(\.type) == kept, "\(name)")
            #expect(provider.requests.contains("public.png") == (kept.count == 2), "\(name)")
        }
        #expect(!ClipboardReader.isPictureFile(nil))
        #expect(!ClipboardReader.isPictureFile(Data("not a reference".utf8)))
    }

    @Test func severalFilesAreKeptAsReferencesWithoutTheirPictures() throws {
        let desk = Desk()
        let png = try picture(width: 20, height: 20, as: .png)
        let items = ["/Volumes/Sample/One.png", "/Volumes/Sample/Two.png"].map { path -> NSPasteboardItem in
            let item = NSPasteboardItem()
            item.setData(URL(fileURLWithPath: path).dataRepresentation, forType: .fileURL)
            item.setData(png, forType: .png)
            return item
        }
        desk.pasteboard.clearContents()
        desk.pasteboard.writeObjects(items)
        desk.look()
        let entry = try #require(desk.entries.first)
        #expect(entry.kind == .files)
        #expect(entry.items.map { $0.map(\.type) } == [[fileURL], [fileURL]])
    }

    /// A picture copied together with text that says nothing is a picture.
    @Test(arguments: ["", " ", "\n \t", "\u{FFFC}", " \u{FFFC}\n"])
    func aPictureCopiedWithBlankTextIsAPicture(_ blank: String) throws {
        let desk = Desk()
        let png = try picture(width: 60, height: 40, as: .png)
        desk.copy(item: [utf8: Data(blank.utf8), "public.png": png, "public.html": Data("<img>".utf8)])
        let entry = try #require(desk.entries.first)
        #expect(entry.kind == .image)
        #expect(entry.items == [[.init(type: "public.png", data: png)]])
        desk.model.prepare()
        #expect(desk.model.details.row(for: entry).title == "Picture")
        #expect(desk.model.details.row(for: entry).kind == "60 × 40 pixels")
    }

    @Test func aPictureCopiedWithTextThatSaysSomethingIsStillText() throws {
        let desk = Desk()
        desk.copy(item: [utf8: Data("a made-up caption".utf8), "public.png": try picture(width: 60, height: 40, as: .png)])
        #expect(desk.entries.first?.kind == .text)
        #expect(desk.texts == ["a made-up caption"])
    }

    /// Looking at the text first does not ask the app that copied for it twice.
    @Test func eachFormatIsAskedForOnce() throws {
        final class Provider: NSObject, NSPasteboardItemDataProvider {
            var values: [String: Data] = [:]
            var requests: [String] = []
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
                requests.append(type.rawValue)
                if let data = values[type.rawValue] {
                    item.setData(data, forType: type)
                }
            }
        }
        for (text, kept) in [(" \u{FFFC}", ["public.png"]), ("made-up", [utf8])] {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let provider = Provider()
            provider.values = [utf8: Data(text.utf8), "public.png": try picture(width: 10, height: 10, as: .png), "com.example.private": Data("private".utf8)]
            let item = NSPasteboardItem()
            item.setDataProvider(provider, forTypes: provider.values.keys.sorted().map { NSPasteboard.PasteboardType($0) })
            pasteboard.clearContents()
            pasteboard.writeObjects([item])

            guard case .entry(let entry) = ClipboardReader.read(pasteboard, at: Date()) else {
                Issue.record("nothing read")
                continue
            }
            #expect(entry.items[0].map(\.type) == kept)
            // The text was looked at; the picture only when it is what is kept; the
            // private format never.
            #expect(provider.requests.filter { $0 == utf8 }.count == 1)
            #expect(provider.requests.filter { $0 == "public.png" }.count == (kept == ["public.png"] ? 1 : 0))
            #expect(!provider.requests.contains("com.example.private"))
        }
    }
}

// MARK: - Work off the main thread

@MainActor
@Suite struct ClipboardRecorderWorkTests {
    /// Making a picture smaller is handed off. Until it is done the picture is not in
    /// the history, and the main thread has done no encoding.
    @Test func aPictureToMakeSmallerIsHandedOffAndFollows() throws {
        let desk = Desk()
        desk.holdsWork = true
        let tiff = try picture(width: 200, height: 120, as: .tiff)
        desk.copy(item: ["public.tiff": tiff])
        #expect(desk.entries.isEmpty)
        #expect(desk.heldWork.count == 1)
        #expect(desk.recorder.entriesOnTheirWay == 1)

        desk.doHeldWork()
        #expect(desk.recorder.entriesOnTheirWay == 0)
        let entry = try #require(desk.entries.first)
        #expect(entry.image?.type == "public.png")
        #expect(entry.byteCount < tiff.count)
        #expect(desk.recorder.facts[entry.id]?.pixelSize == .init(width: 200, height: 120))
    }

    /// With the reader told not to, the picture stays as it came: the recorder does
    /// that part itself, elsewhere.
    @Test func theReaderLeavesAPictureAsItCameWhenTold() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let tiff = try picture(width: 100, height: 60, as: .tiff)
        pasteboard.clearContents()
        pasteboard.setData(tiff, forType: .tiff)
        guard case .entry(let raw) = ClipboardReader.read(pasteboard, at: Date(), compacting: false) else {
            Issue.record("nothing read")
            return
        }
        #expect(raw.image == .init(type: "public.tiff", data: tiff))
        #expect(ClipboardReader.needsCompacting(raw))
        let compacted = ClipboardReader.compacted(raw)
        #expect(compacted.image?.type == "public.png")
        #expect(!ClipboardReader.needsCompacting(compacted))
        #expect(!ClipboardReader.needsCompacting(ClipboardEntry(date: Date(), kind: .text, items: [[.init(type: "public.tiff", data: tiff)]])))
    }

    /// A small copy made while a picture is still on its way waits behind it, so that
    /// the history has them in the order they were copied.
    @Test func copiesReachTheHistoryInTheOrderTheyWereMade() throws {
        let desk = Desk()
        desk.holdsWork = true
        desk.copy(item: ["public.tiff": try picture(width: 200, height: 120, as: .tiff)])
        desk.copy("copied after the picture")
        desk.copy("and one more")
        #expect(desk.entries.isEmpty)
        #expect(desk.heldWork.count == 3)

        desk.doHeldWork()
        #expect(desk.entries.map(\.kind) == [.text, .text, .image])
        #expect(desk.texts == ["and one more", "copied after the picture", nil])
        // Every copy is worked on that way, a small one too: it is looked at for a
        // credential before it reaches the history.
        desk.copy("small and held")
        #expect(desk.texts.first == "and one more")
        #expect(desk.heldWork.count == 1)
        desk.doHeldWork()
        #expect(desk.texts.first == "small and held")
    }

    /// Text, small or large, is described and made searchable off the main thread.
    @Test func textIsWorkedOnOffTheMainThread() {
        let desk = Desk()
        desk.holdsWork = true
        desk.copy("small")
        #expect(desk.entries.isEmpty)
        #expect(desk.heldWork.count == 1)
        desk.doHeldWork()
        #expect(desk.texts == ["small"])

        desk.copy(String(repeating: "made-up words\n", count: 30_000))
        #expect(desk.entries.count == 1)
        #expect(desk.heldWork.count == 1)
        desk.doHeldWork()
        #expect(desk.entries.count == 2)
        #expect(desk.recorder.facts[desk.entries[0].id]?.digest.readings.first?.kind == "Text, 30000 lines")
    }

    /// What is cleared stays cleared: a copy made before and still on its way is not
    /// kept afterwards.
    @Test func aCopyOnItsWayWhenTheHistoryIsClearedIsNotKept() throws {
        let desk = Desk()
        desk.copy("kept before")
        desk.holdsWork = true
        desk.copy(item: ["public.tiff": try picture(width: 200, height: 120, as: .tiff)])
        desk.recorder.clear()
        desk.doHeldWork()
        #expect(desk.entries.isEmpty)
        #expect(desk.recorder.entriesOnTheirWay == 0)
        #expect(desk.log.last == "not kept: the history was cleared while one image was on its way")
        // The next copy is kept as ever.
        desk.holdsWork = false
        desk.copy("after")
        #expect(desk.texts == ["after"])
    }

    /// A copy over the limit that cannot be made smaller is turned away without
    /// being worked on.
    @Test func aCopyOverTheLimitIsNotWorkedOn() {
        let desk = Desk(limits: .init(bytesPerEntry: 1_000))
        desk.holdsWork = true
        desk.copy(String(repeating: "x", count: 2_000))
        #expect(desk.heldWork.isEmpty)
        #expect(desk.entries.isEmpty)
        #expect(desk.log.last?.hasPrefix("not kept: text of") == true)
    }

    /// The panel opens on the newest copy also when that copy arrives a moment later,
    /// unless the user has done something in the panel meanwhile.
    @Test func aCopyThatArrivesAfterThePanelOpenedIsSelectedUnlessTheUserMovedOn() throws {
        let desk = Desk()
        desk.copy("one")
        desk.copy("two")
        desk.holdsWork = true
        desk.pasteboard.clearContents()
        desk.pasteboard.setData(try picture(width: 200, height: 120, as: .tiff), forType: .tiff)
        // Opening looks at the clipboard, which hands the picture off.
        desk.model.prepare()
        #expect(desk.selected == "two")
        desk.doHeldWork()
        #expect(desk.model.selectedEntry?.kind == .image)
        #expect(desk.model.selectedIndex == 0)

        // Once the user has moved, a late arrival leaves the selection alone.
        desk.pasteboard.clearContents()
        desk.pasteboard.setData(try picture(width: 220, height: 120, as: .tiff), forType: .tiff)
        desk.model.prepare()
        desk.model.perform(.move(.down))
        #expect(desk.selected == "two")
        desk.doHeldWork()
        #expect(desk.selected == "two")
        #expect(desk.entries.count == 4)
    }
}

/// The same through the panel's controller, which is how the panel really opens.
@MainActor
@Suite struct ClipboardPanelOpeningTests {
    private func controller(on desk: Desk) -> ClipboardPanelController {
        var environment = ClipboardPaster.Environment()
        environment.frontApp = { nil }
        environment.log = { _ in }
        let controller = ClipboardPanelController(recorder: desk.recorder, paster: ClipboardPaster(environment: environment))
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        controller.model.environment.canPaste = { true }
        controller.model.details.lookUp = { _ in nil }
        return controller
    }

    @Test func aPictureStillOnItsWayWhenThePanelOpensIsSelectedWhenItArrives() throws {
        let desk = Desk()
        desk.copy("one")
        let controller = controller(on: desk)
        desk.holdsWork = true
        desk.pasteboard.clearContents()
        desk.pasteboard.setData(try picture(width: 200, height: 120, as: .tiff), forType: .tiff)

        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.model.selectedEntry?.text == "one")
        desk.doHeldWork()
        #expect(controller.model.selectedEntry?.kind == .image)
    }

    /// The keys reach the model through the controller as they do from the keyboard.
    @Test func theKeysOfThePanelWorkThroughTheController() {
        let desk = Desk()
        ["one", "two", "three"].forEach { desk.copy($0) }
        let controller = controller(on: desk)
        controller.toggle()

        // Type "t", then Backspace: nothing is removed.
        #expect(controller.handleKey(keyDown(17, "t")))
        #expect(controller.model.visible.map(\.text) == ["three", "two"])
        #expect(controller.handleKey(keyDown(51)))
        #expect(controller.model.query.isEmpty)
        #expect(desk.entries.count == 3)
        // Space opens the preview, Escape closes it, and the panel is still open.
        #expect(controller.handleKey(keyDown(49, " ")))
        #expect(controller.model.preview != nil)
        #expect(controller.handleKey(keyDown(53)))
        #expect(controller.model.preview == nil)
        #expect(controller.isOpen)
        // ⌘P pins, ⌘2 pastes the second row and closes.
        #expect(controller.handleKey(keyDown(35, "p", [.command])))
        #expect(desk.entries.first?.isPinned == true)
        #expect(controller.handleKey(keyDown(19, "2", [.command])))
        #expect(!controller.isOpen)
        #expect(desk.pasteboard.string(forType: .string) == "two")
        // Escape with nothing typed and nothing previewed closes the panel.
        controller.toggle()
        #expect(controller.handleKey(keyDown(53)))
        #expect(!controller.isOpen)
    }
}

// MARK: - Letting go of what is removed

@MainActor
@Suite struct ClipboardForgettingTests {
    @Test func whatIsWorkedOutOfAnEntryGoesWithIt() {
        let desk = Desk()
        desk.copy("one", in: "com.apple.Notes")
        desk.copy("two", in: "com.apple.Safari")
        desk.copy("three", in: "com.apple.Safari")
        #expect(desk.recorder.facts.count == 3)
        #expect(desk.model.details.counts.entries == 3)
        #expect(desk.model.details.counts.apps == 2)

        let one = desk.entry("one").id
        desk.recorder.remove(one)
        #expect(desk.forgotten == [[one]])
        #expect(desk.recorder.facts[one] == nil)
        #expect(desk.recorder.facts.count == 2)
        #expect(desk.model.details.counts.entries == 2)
        // The app only that entry came from is let go of too.
        #expect(desk.model.details.counts.apps == 1)

        desk.recorder.clear()
        #expect(desk.forgotten.count == 2)
        #expect(desk.forgotten.last?.count == 2)
        #expect(desk.recorder.facts.isEmpty)
        #expect(desk.model.details.counts.entries == 0)
        #expect(desk.model.details.counts.apps == 0)
        #expect(desk.model.visible.isEmpty)
        #expect(desk.model.selectedID == nil)
    }

    /// An entry given up for a newer copy is let go of like one that was removed.
    @Test func anEntryGivenUpForANewerCopyIsLetGoOf() {
        let desk = Desk(limits: .init(entries: 2))
        desk.copy("one")
        desk.copy("two")
        let one = desk.entry("one").id
        desk.copy("three")
        #expect(desk.forgotten == [[one]])
        #expect(desk.recorder.facts.count == 2)
        #expect(desk.model.details.counts.entries == 2)
    }

    /// Nothing is let go of when nothing leaves: a repeated copy, a paste, a pin.
    @Test func nothingIsForgottenWhileEverythingStays() {
        let desk = Desk()
        desk.copy("one")
        desk.copy("two")
        desk.copy("one")
        desk.recorder.put(desk.entry("two"))
        desk.recorder.togglePin(desk.entry("one").id)
        #expect(desk.forgotten.isEmpty)
        #expect(desk.recorder.facts.count == 2)
    }

    /// An entry that leaves while its small picture is being made: the picture is not
    /// kept when it arrives.
    @Test func aThumbnailStillBeingMadeForAnEntryThatLeftIsDropped() throws {
        let thumbnails = ClipboardThumbnails()
        let entry = ClipboardEntry(date: Date(), kind: .image, items: [[.init(type: "public.png", data: try picture(width: 40, height: 30, as: .png))]])
        let other = ClipboardEntry(date: Date(), kind: .image, items: [[.init(type: "public.png", data: try picture(width: 41, height: 30, as: .png))]])
        var made = 0
        let late = thumbnails.load(entry) { data in
            made += 1
            // The entry is removed while its picture is being scaled.
            thumbnails.forget([entry.id])
            return ClipboardThumbnails.thumbnail(of: data)
        }
        #expect(made == 1)
        #expect(late == nil)
        #expect(thumbnails.count == 0)
        #expect(thumbnails.cached(entry) == nil)

        // The same when everything is forgotten meanwhile.
        #expect(thumbnails.load(other) != nil)
        let cleared = thumbnails.load(entry) { data in
            thumbnails.forgetEverything()
            return ClipboardThumbnails.thumbnail(of: data)
        }
        #expect(cleared == nil)
        #expect(thumbnails.count == 0)

        // Once nothing is being made, nothing is held against an entry any more.
        #expect(thumbnails.load(other) != nil)
        #expect(thumbnails.count == 1)
    }

    /// The row's menu offers plain text by the entry's kind, which reads nothing the
    /// entry holds: text has its text and files have their paths, a picture has neither.
    @Test func whichEntriesHavePlainTextIsKnownFromTheirKind() throws {
        let desk = Desk()
        desk.copy("made-up")
        desk.copy(files: ["/Volumes/Sample/One.txt"])
        desk.copy(item: ["public.png": try picture(width: 30, height: 20, as: .png)])
        desk.copy(item: [utf8: Data("named".utf8), "public.url": Data("https://example.com".utf8)])
        #expect(desk.entries.count == 4)
        for entry in desk.entries {
            #expect((entry.kind != .image) == (entry.plainText != nil))
        }
    }

    @Test func thumbnailsLetGoOfTheEntriesTheyAreTold() throws {
        let thumbnails = ClipboardThumbnails()
        let entries = try (0..<3).map { index in
            ClipboardEntry(date: Date(), kind: .image, items: [[.init(type: "public.png", data: try picture(width: 40 + index, height: 30, as: .png))]])
        }
        for entry in entries {
            #expect(thumbnails.load(entry) != nil)
        }
        #expect(thumbnails.count == 3)

        thumbnails.forget([entries[0].id, UUID()])
        #expect(thumbnails.count == 2)
        #expect(thumbnails.cached(entries[0]) == nil)
        #expect(thumbnails.cached(entries[1]) != nil)
        // Asked for again, it is made again: nothing stops an entry that is still there.
        #expect(thumbnails.load(entries[0]) != nil)
        #expect(thumbnails.count == 3)

        thumbnails.forgetEverything()
        #expect(thumbnails.count == 0)
        // What is not a picture has no thumbnail and leaves nothing behind.
        #expect(thumbnails.load(ClipboardEntry(date: Date(), kind: .text, items: [[.init(type: utf8, data: Data("x".utf8))]])) == nil)
        #expect(thumbnails.count == 0)
    }
}

// MARK: - Rows worked out ahead of drawing

@MainActor
@Suite struct ClipboardRowsAheadTests {
    /// What the recorder worked out of an entry is what the row shows; the entry is
    /// not read again for it.
    @Test func theRowsUseWhatWasWorkedOutWhenTheEntryWasTakenIn() {
        let details = ClipboardRowDetails()
        details.lookUp = { _ in nil }
        let entry = ClipboardEntry(date: Date(), kind: .text, items: [[.init(type: utf8, data: Data("what the entry holds".utf8))]])
        let handed = ClipboardFacts(
            digest: ClipboardDigest(readings: [ClipboardSummary(flavor: .text, title: "what was worked out", kind: "Text")], searchText: "worked out"),
            pixelSize: nil
        )
        details.show([entry], facts: [entry.id: handed])
        #expect(details.row(for: entry).title == "what was worked out")
        #expect(details.matches(entry, words: ["worked"]))
        #expect(!details.matches(entry, words: ["holds"]))
    }

    /// The icon of a copied file is found once, when the history changes, however
    /// often its row is drawn.
    @Test func aFilesIconIsFoundOnce() {
        let desk = Desk()
        desk.copy(files: ["/Volumes/Sample/One.txt"])
        desk.copy("text has no file icon")
        #expect(desk.iconLookups == 1)
        let file = desk.entries[1]
        for _ in 0..<5 {
            #expect(desk.model.details.row(for: file).fileIcon != nil)
        }
        desk.copy("another")
        desk.model.prepare()
        desk.model.perform(.move(.down))
        #expect(desk.iconLookups == 1)
        #expect(desk.model.details.row(for: desk.entry("another")).fileIcon == nil)
    }

    /// Each app is found once, and a row says where its entry came from last.
    @Test func eachAppIsFoundOnceAndARepeatedCopyChangesItsRow() {
        let desk = Desk()
        desk.copy("one", in: "com.apple.Safari")
        desk.copy("two", in: "com.apple.Safari")
        #expect(desk.lookups == 1)
        #expect(desk.model.details.row(for: desk.entry("two")).app?.name == "Safari")
        #expect(desk.model.details.matches(desk.entry("two"), words: ["safari"]))

        // Copied again elsewhere while already at the top: the same order, another app.
        desk.copy("two", in: "com.apple.Notes")
        #expect(desk.texts == ["two", "one"])
        #expect(desk.model.details.row(for: desk.entry("two")).app?.name == "Notes")
        #expect(desk.model.details.matches(desk.entry("two"), words: ["notes"]))
        #expect(!desk.model.details.matches(desk.entry("two"), words: ["safari"]))
    }

    /// A picture's size comes from what was worked out, not from reading the picture
    /// while drawing.
    @Test func aPicturesSizeIsWorkedOutOnce() throws {
        let desk = Desk()
        desk.copy(item: ["public.png": try picture(width: 64, height: 48, as: .png)], in: "com.apple.Safari")
        let entry = desk.entries[0]
        #expect(desk.recorder.facts[entry.id]?.pixelSize == .init(width: 64, height: 48))
        #expect(desk.model.details.text(for: entry, now: desk.time).detail == "64 × 48 pixels · Safari · just now")
    }

    /// An entry that is not in the history as shown is described on the spot, and
    /// nothing of it is kept.
    @Test func anEntryOutsideTheHistoryIsDescribedWithoutBeingKept() {
        let details = ClipboardRowDetails()
        details.lookUp = { _ in ClipboardRowDetails.App(name: "Notes", icon: nil) }
        let entry = ClipboardEntry(date: Date(), kind: .text, items: [[.init(type: utf8, data: Data("made-up".utf8))]], source: "com.apple.Notes")
        #expect(details.row(for: entry).title == "made-up")
        #expect(details.row(for: entry).app?.name == "Notes")
        #expect(details.counts.entries == 0)
        #expect(details.counts.apps == 0)
        details.show([entry])
        #expect(details.counts.entries == 1)
        details.forgetEverything()
        #expect(details.counts.entries == 0)
        #expect(details.counts.apps == 0)
    }
}
