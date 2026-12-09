import AppKit
import Combine
import CutterCore

/// What the clipboard-history panel shows and what its keys do.
///
/// The panel has no text field. What is typed while it is open narrows the list to the
/// entries that hold it, and the keys that would edit a text field, Backspace and
/// Space, act on what was typed for as long as there is any.
final class ClipboardPanelModel: ObservableObject {
    enum Move: Equatable {
        case up, down, first, last
    }

    enum Command: Equatable {
        case move(Move)
        /// Put the entry on the clipboard and paste it into the app in front.
        case paste
        /// The same with the entry's text alone, without its formatting.
        case pastePlain
        /// Paste the row with this number, counted from one, as the list stands.
        case pasteRow(Int)
        /// Put the entry on the clipboard and leave the pasting to the user.
        case copy
        /// Take the entry out of the history.
        case remove
        /// Forget everything that is not pinned.
        case clear
        /// Pin the entry, or let go of it.
        case togglePin
        /// Show the selected entry in full, or stop showing it.
        case togglePreview
        /// Move the preview by so many pages, down when positive.
        case scrollPreview(Int)
        /// Add to what is typed.
        case type(String)
        /// Take the last character off what is typed, or the last word.
        case deleteBackward
        case deleteWordBackward
        /// Select all of what is typed, or all of the text the preview shows.
        case selectAll
        /// In the preview of a hidden entry: show it, or stop showing it.
        case toggleReveal
        /// Escape: out of the preview, then out of the filter, then out of the panel.
        case escape
        case close
    }

    /// What fills the panel.
    enum Content: Equatable {
        case list
        /// Allowed to read, and nothing copied yet.
        case empty
        /// macOS will ask before Cutter may read, and has not been made to ask yet.
        case needsToAsk
        /// macOS asks each time; the setting that ends that is in System Settings.
        case needsSetting
        case denied
    }

    /// Everything the model does to the world, replaceable in tests.
    struct Environment {
        var close: () -> Void = {}
        /// Pastes into the app in front, once the panel has let go of the keyboard.
        var pasteIntoFrontApp: () -> Void = {}
        var openPrivacySettings: () -> Void = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") {
                NSWorkspace.shared.open(url)
            }
        }
        /// Whether Cutter can paste into other apps, which takes Accessibility access.
        var canPaste: () -> Bool = { AXIsProcessTrusted() }
        /// On the next turn of the run loop, when the panel is gone.
        var afterClosing: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
        /// Scrolls what the preview shows by so many pages.
        var scrollPreview: (Int) -> Void = { _ in }
        /// A picture is made ready for the preview off the main thread.
        var inBackground: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
        var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    }

    /// How much can be typed. More than anyone searches for.
    static let queryLimit = 200
    /// How many rows, from the first, are pasted by ⌘ and their number.
    static let numberedRows = 9

    let recorder: ClipboardRecorder
    /// What the rows say about their entries, kept in step with the history here.
    let details: ClipboardRowDetails
    @Published var selectedID: ClipboardEntry.ID?
    /// What was typed since the panel opened.
    @Published private(set) var query = ""
    /// Whether all of what was typed is selected, as ⌘A selects the contents of a text
    /// field: the next character typed takes its place, and Backspace clears it. There
    /// is no selecting a part of it. It is selected for typing over only: no key puts
    /// what was typed on the clipboard.
    @Published private(set) var queryIsSelected = false
    /// The selected entry in full, while it is being shown.
    @Published private(set) var preview: ClipboardPreview?
    /// The entries listed: all of them, or those that hold what was typed.
    private(set) var visible: [ClipboardEntry] = []
    var environment: Environment
    private var recorderChanges: Set<AnyCancellable> = []
    /// Until the user does something in the panel, the selection stays on the newest
    /// copy, also one that arrives a moment after the panel opened.
    private var followsNewest = false

    init(recorder: ClipboardRecorder, details: ClipboardRowDetails = ClipboardRowDetails(), environment: Environment = Environment()) {
        self.recorder = recorder
        self.details = details
        self.environment = environment
        // What the recorder publishes, this publishes too, so that one model drives the view.
        recorder.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &recorderChanges)
        // The history as it is about to be, now and at every change.
        recorder.$history.sink { [weak self] history in
            self?.historyChanged(to: history.entries)
        }.store(in: &recorderChanges)
    }

    var entries: [ClipboardEntry] {
        recorder.history.entries
    }

    var selectedEntry: ClipboardEntry? {
        visible.first { $0.id == selectedID }
    }

    /// Where the selected entry is in the list.
    var selectedIndex: Int? {
        visible.firstIndex { $0.id == selectedID }
    }

    var isFiltering: Bool {
        !query.isEmpty
    }

    var canPaste: Bool {
        environment.canPaste()
    }

    var content: Content {
        if !entries.isEmpty {
            return .list
        }
        switch recorder.access {
        case .allowed: return .empty
        case .asks(listed: false): return .needsToAsk
        case .asks(listed: true): return .needsSetting
        case .denied: return .denied
        }
    }

    // MARK: - Opening and closing

    /// The panel is about to open: nothing is typed, nothing is previewed, and the
    /// newest copy is the selected one. A copy made a moment ago, since the recorder
    /// last looked, is taken in first.
    func prepare() {
        recorder.refreshAccess()
        recorder.check()
        query = ""
        queryIsSelected = false
        preview = nil
        list(entries)
        selectedID = restingSelection
        followsNewest = true
    }

    /// The panel has closed, or is about to be watched afresh right after `prepare()`.
    /// What was typed and what was previewed are let go of.
    func panelClosed() {
        if !query.isEmpty {
            query = ""
            list(entries)
        }
        queryIsSelected = false
        preview = nil
    }

    /// With nothing typed, the newest copy: the first entry that is not pinned. Pinned
    /// entries are above it and a key away. With something typed, the first match.
    private var restingSelection: ClipboardEntry.ID? {
        if query.isEmpty, let newest = visible.first(where: { !$0.isPinned }) {
            return newest.id
        }
        return visible.first?.id
    }

    // MARK: - Keeping in step with the history

    private func historyChanged(to entries: [ClipboardEntry]) {
        list(entries)
        if followsNewest, query.isEmpty {
            selectedID = restingSelection
        } else if selectedID == nil || !visible.contains(where: { $0.id == selectedID }) {
            selectedID = restingSelection
        }
        refreshPreview()
    }

    /// Works out the rows and which of them are listed.
    private func list(_ entries: [ClipboardEntry]) {
        details.show(entries, facts: recorder.facts)
        let words = ClipboardSearch.words(of: query)
        visible = words.isEmpty ? entries : entries.filter { details.matches($0, words: words) }
    }

    // MARK: - Commands

    func perform(_ command: Command) {
        followsNewest = false
        // What a selection means is settled here: typing and deleting act on all of
        // what was selected, scrolling leaves it, and anything else lets go of it.
        let actsOnWholeQuery = queryIsSelected
        switch command {
        case .selectAll, .scrollPreview:
            break
        default:
            deselect()
        }
        switch command {
        case .move(let move):
            self.move(move)
        case .paste:
            switch content {
            case .list:
                if let entry = selectedEntry {
                    paste(entry)
                }
            case .needsToAsk:
                askMacOS()
            case .needsSetting, .denied:
                openPrivacySettings()
            case .empty:
                break
            }
        case .pastePlain:
            if content == .list {
                if let entry = selectedEntry {
                    pastePlain(entry)
                }
            } else {
                perform(.paste)
            }
        case .pasteRow(let number):
            if content == .list, visible.prefix(Self.numberedRows).indices.contains(number - 1) {
                let entry = visible[number - 1]
                selectedID = entry.id
                paste(entry)
            }
        case .copy:
            if let entry = selectedEntry {
                copy(entry)
            }
        case .remove:
            removeSelected()
        case .clear:
            recorder.clear()
        case .togglePin:
            if let entry = selectedEntry {
                togglePin(entry)
            }
        case .togglePreview:
            if preview != nil {
                preview = nil
            } else if let entry = selectedEntry {
                show(entry)
            }
        case .scrollPreview(let pages):
            if preview != nil {
                environment.scrollPreview(pages)
            }
        case .type(let characters):
            guard content == .list else {
                return
            }
            // What is typed over a selection takes its place.
            let before = actsOnWholeQuery ? "" : query
            // A filter does not begin with a space.
            let typed = before.isEmpty ? String(characters.drop(while: { $0 == " " })) : characters
            setQuery(String((before + typed).prefix(Self.queryLimit)))
        case .deleteBackward:
            setQuery(actsOnWholeQuery ? "" : String(query.dropLast()))
        case .selectAll:
            selectAll()
        case .toggleReveal:
            if let preview, preview.isOfHiddenEntry, let entry = selectedEntry {
                show(entry, revealed: !preview.isRevealed)
            }
        case .deleteWordBackward:
            guard !actsOnWholeQuery else {
                setQuery("")
                return
            }
            var shorter = Substring(query)
            while shorter.last == " " {
                shorter.removeLast()
            }
            while let last = shorter.last, last != " " {
                shorter.removeLast()
            }
            setQuery(String(shorter))
        case .escape:
            if preview != nil {
                preview = nil
            } else if !query.isEmpty {
                setQuery("")
            } else {
                environment.close()
            }
        case .close:
            environment.close()
        }
    }

    /// ⌘A. In the preview of a text, all of the text shown is selected; in the list,
    /// all of what was typed. Where there is nothing to select, nothing happens: the
    /// key is the panel's all the same and goes no further.
    private func selectAll() {
        if preview != nil {
            if case .text = preview?.content {
                preview?.textIsSelected = true
            }
        } else if content == .list, !query.isEmpty {
            queryIsSelected = true
        }
    }

    private func deselect() {
        if queryIsSelected {
            queryIsSelected = false
        }
        if preview?.textIsSelected == true {
            preview?.textIsSelected = false
        }
    }

    /// Typing ends the preview and selects the first match. Emptying what was typed
    /// brings the whole list back around the entry that was selected.
    private func setQuery(_ new: String) {
        queryIsSelected = false
        guard new != query else {
            return
        }
        query = new
        preview = nil
        list(entries)
        if !query.isEmpty || selectedEntry == nil {
            selectedID = restingSelection
        }
    }

    /// Puts the entry on the clipboard, gives the keyboard back, and pastes. In that
    /// order: the app in front can only take the paste once the panel has let go.
    func paste(_ entry: ClipboardEntry) {
        followsNewest = false
        recorder.put(entry)
        environment.close()
        environment.pasteIntoFrontApp()
    }

    /// The same with the entry's text alone: no fonts, colours or links come along.
    /// Copied files go as their paths. A picture has no text and is pasted as it is.
    func pastePlain(_ entry: ClipboardEntry) {
        followsNewest = false
        recorder.putPlainText(entry)
        environment.close()
        environment.pasteIntoFrontApp()
    }

    func copy(_ entry: ClipboardEntry) {
        followsNewest = false
        recorder.put(entry)
        environment.close()
    }

    /// Hides an entry like a credential, or shows normally one that is hidden. A
    /// preview of it starts over, without showing it.
    func toggleHidden(_ entry: ClipboardEntry) {
        followsNewest = false
        deselect()
        recorder.setHidden(!entry.isHidden, for: entry.id)
    }

    func togglePin(_ entry: ClipboardEntry) {
        followsNewest = false
        deselect()
        selectedID = entry.id
        recorder.togglePin(entry.id)
    }

    func remove(_ entry: ClipboardEntry) {
        selectedID = entry.id
        perform(.remove)
    }

    /// The panel closes first: the question macOS puts up takes the keyboard.
    func askMacOS() {
        environment.close()
        environment.afterClosing { [recorder] in
            recorder.askMacOS()
        }
    }

    func openPrivacySettings() {
        environment.close()
        environment.openPrivacySettings()
    }

    private func move(_ move: Move) {
        guard !visible.isEmpty else {
            selectedID = nil
            return
        }
        let current = selectedIndex
        let index: Int
        switch move {
        case .up: index = max((current ?? 0) - 1, 0)
        case .down: index = min((current ?? -1) + 1, visible.count - 1)
        case .first: index = 0
        case .last: index = visible.count - 1
        }
        selectedID = visible[index].id
        refreshPreview()
    }

    /// After a removal the entry that takes its place in the list is selected, so that
    /// several can be removed in a row.
    private func removeSelected() {
        guard let index = selectedIndex else {
            return
        }
        let removed = visible[index].id
        let next = visible.indices.contains(index + 1) ? visible[index + 1] : (index > 0 ? visible[index - 1] : nil)
        selectedID = next?.id
        recorder.remove(removed)
    }

    // MARK: - The preview

    /// Shows an entry in full. Text and file names are there at once; a picture is
    /// read at a size that fills the panel off the main thread and follows.
    ///
    /// A hidden entry opens without being shown. `revealed` shows it, for as long as
    /// this preview of it lasts: selecting another entry, closing the preview or the
    /// panel, and opening it again all start without.
    func show(_ entry: ClipboardEntry, revealed: Bool = false) {
        followsNewest = false
        queryIsSelected = false
        selectedID = entry.id
        var preview = ClipboardPreview(entry, row: details.row(for: entry), isRevealed: revealed)
        guard preview.needsPicture, let data = entry.image?.data else {
            self.preview = preview
            return
        }
        preview.picture = nil
        self.preview = preview
        let id = entry.id
        environment.inBackground { [environment] in
            let picture = ClipboardPreview.picture(of: data)
            environment.onMain { [weak self] in
                // Only if that entry is still the one being shown.
                guard let self, self.preview?.id == id else {
                    return
                }
                self.preview?.picture = picture
            }
        }
    }

    /// The preview shows the selected entry; when that changes or goes, so does it.
    private func refreshPreview() {
        guard let preview else {
            return
        }
        guard let entry = selectedEntry else {
            self.preview = nil
            return
        }
        // Another entry, or the same one hidden or shown by hand meanwhile.
        if entry.id != preview.id || entry.isHidden != preview.isOfHiddenEntry {
            show(entry)
        }
    }

    // MARK: - Keys

    /// What a key press means in the panel as it is now, or nil when the panel has no
    /// use for it.
    func command(for event: NSEvent) -> Command? {
        guard let command = Self.command(for: event, isFiltering: isFiltering, isPreviewing: preview != nil) else {
            return nil
        }
        // Typing narrows a list. Where there is none, the keys are not the panel's.
        if case .type = command, content != .list {
            return nil
        }
        return command
    }

    /// The keys of the digit row, 1 to 9, by where they are on the keyboard: on some
    /// layouts they type something else without Shift.
    static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    static func command(for event: NSEvent, isFiltering: Bool = false, isPreviewing: Bool = false) -> Command? {
        guard event.type == .keyDown else {
            return nil
        }
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        switch (modifiers, event.keyCode) {
        case ([], KeyCode.upArrow): return .move(.up)
        case ([], KeyCode.downArrow): return .move(.down)
        case ([], KeyCode.home), ([.command], KeyCode.upArrow): return .move(.first)
        case ([], KeyCode.end), ([.command], KeyCode.downArrow): return .move(.last)
        case ([], KeyCode.returnKey), ([], KeyCode.keypadEnter): return .paste
        case ([.shift], KeyCode.returnKey), ([.shift], KeyCode.keypadEnter): return .pastePlain
        // Backspace edits what was typed for as long as there is any of it, and never
        // removes an entry then.
        case ([], KeyCode.delete), ([], KeyCode.forwardDelete), ([.shift], KeyCode.delete):
            return isFiltering ? .deleteBackward : .remove
        case ([.option], KeyCode.delete): return isFiltering ? .deleteWordBackward : nil
        case ([.command], KeyCode.delete), ([.command], KeyCode.forwardDelete): return .remove
        case ([.command, .shift], KeyCode.delete): return .clear
        case ([], KeyCode.escape): return .escape
        // Space closes the preview it opened, also over a filter; otherwise it is a
        // character of what is typed once something is typed.
        case ([], KeyCode.space), ([.shift], KeyCode.space):
            return isPreviewing || !isFiltering ? .togglePreview : .type(" ")
        case ([], KeyCode.pageDown): return isPreviewing ? .scrollPreview(1) : nil
        case ([], KeyCode.pageUp): return isPreviewing ? .scrollPreview(-1) : nil
        default: break
        }
        if modifiers == [.command] {
            if let digit = digitKeyCodes.firstIndex(of: event.keyCode) {
                return .pasteRow(digit + 1)
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": return .selectAll
            case "r": return isPreviewing ? .toggleReveal : nil
            case "c": return .copy
            case "w": return .close
            case "p": return .togglePin
            // What Finder shows a file in full with.
            case "y": return .togglePreview
            default: return nil
            }
        }
        // Anything that types a character narrows the list. Option is how some
        // characters are typed; with Command or Control held, a key is not typing.
        guard modifiers.isSubset(of: [.shift, .option]), let characters = event.characters, isPrintable(characters) else {
            return nil
        }
        return .type(characters)
    }

    /// Whether these are characters to type: not the codes that stand for the arrow
    /// and function keys, and not a control character.
    static func isPrintable(_ characters: String) -> Bool {
        !characters.isEmpty && characters.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
                && !(0x80...0x9F).contains(scalar.value)
        }
    }
}
