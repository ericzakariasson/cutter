import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

// Every credential here is made up and put together from pieces when a test runs: no
// line of this file holds anything shaped like a real key or token. The tests copy to
// pasteboards of their own, never to the general one.

private let utf8 = "public.utf8-plain-text"

/// So many characters that look random, the same every time.
private func filler(_ count: Int, from alphabet: String = "aZ3kQ9mX7pL2vB8nR5tY1wC6dF4gH0jS") -> String {
    let characters = Array(alphabet)
    return String((0..<count).map { characters[($0 * 7 + 3) % characters.count] })
}

private func joined(_ pieces: String...) -> String {
    pieces.joined()
}

/// A made-up token of a kind the history recognises, and three more credentials.
private let token = joined("ghp", "_", filler(36))
private let apiKey = joined("sk", "-", "proj-", filler(48))
private let address = joined("postgres", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "db.example.com", "/sample")
private let setting = joined("DB_PASS", "WORD", "=", "m4de-Up-w0rd")

/// Every run of five characters of a secret, to look for in what is shown.
private func pieces(of secret: String) -> [String] {
    let characters = Array(secret)
    guard characters.count >= 5 else {
        return [secret]
    }
    return (0...(characters.count - 5)).map { String(characters[$0..<($0 + 5)]) }
}

private func shows(_ shown: String, anythingOf secret: String) -> Bool {
    let shown = shown.lowercased()
    return pieces(of: secret).contains { shown.contains($0.lowercased()) }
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
    var iconLookups = 0
    private(set) var recorder: ClipboardRecorder!
    private(set) var model: ClipboardPanelModel!

    init() {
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
        recorder = ClipboardRecorder(pasteboard: pasteboard, environment: environment)
        recorder.onForgotten = { [unowned self] in forgotten.append($0) }

        let details = ClipboardRowDetails()
        details.home = "/Users/sample"
        let apps = ["com.apple.Safari": "Safari", "com.apple.Notes": "Notes", "com.apple.Terminal": "Terminal", "com.1password.1password": "1Password"]
        details.lookUp = { identifier in apps[identifier].map { ClipboardRowDetails.App(name: $0, icon: nil) } }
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
        panel.inBackground = { $0() }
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

    func doHeldWork() {
        let work = heldWork
        heldWork = []
        work.forEach { $0() }
    }

    var entries: [ClipboardEntry] {
        recorder.history.entries
    }

    func entry(_ text: String) -> ClipboardEntry {
        entries.first { $0.text == text }!
    }

    func type(_ text: String) {
        for character in text {
            model.perform(.type(String(character)))
        }
    }

    /// Everything a row puts on the screen or reads out, and what is searched of it.
    func everythingShown(of entry: ClipboardEntry) -> String {
        let row = model.details.row(for: entry)
        let text = model.details.text(for: entry, now: time)
        return [row.title, row.kind, row.searchText, row.summary.title, row.summary.kind, text.title, text.detail].joined(separator: " ")
    }

    /// What is on the pasteboard now, by format.
    var onPasteboard: [String] {
        (pasteboard.pasteboardItems ?? []).flatMap { $0.types.map(\.rawValue) }
            .filter { $0 != "public.utf16-external-plain-text" }.sorted()
    }
}

// MARK: - Taking a credential in

@MainActor
@Suite struct ClipboardCredentialCaptureTests {
    @Test func aCopiedCredentialIsRecognisedAndHidden() {
        let desk = Desk()
        desk.copy("made-up words")
        desk.copy(token, in: "com.apple.Terminal")
        desk.copy(apiKey)
        desk.copy(address)
        desk.copy(setting)
        #expect(desk.entries.map(\.secret) == [.password, .credentialsURL, .apiKey, .accessToken, nil])
        #expect(desk.entries.map(\.isHidden) == [true, true, true, true, false])
        // What it holds is what was copied, whole.
        #expect(desk.entries.map(\.text) == [setting, address, apiKey, token, "made-up words"])
    }

    /// The looking happens in the work that is handed off the main thread, and the
    /// entry is not in the history, and so not on the screen, before it is done.
    @Test func aCopyIsNotShownBeforeItHasBeenLookedAt() {
        let desk = Desk()
        desk.holdsWork = true
        desk.copy(token)
        #expect(desk.entries.isEmpty)
        #expect(desk.heldWork.count == 1)
        #expect(desk.model.visible.isEmpty)

        desk.doHeldWork()
        #expect(desk.entries.count == 1)
        #expect(desk.entries[0].isHidden)
        #expect(desk.model.details.row(for: desk.entries[0]).summary.flavor == .hidden)
    }

    /// Formatted text is recognised by the plain text behind it, and keeps its formats.
    @Test func formattedTextIsRecognisedByItsPlainText() {
        let desk = Desk()
        desk.copy(item: [utf8: Data(token.utf8), "public.rtf": Data("{\\rtf1 made-up}".utf8), "public.html": Data("<b>made-up</b>".utf8)])
        #expect(desk.entries[0].secret == .accessToken)
        #expect(desk.entries[0].items[0].map(\.type).sorted() == ["public.html", "public.rtf", utf8])
    }

    @Test func aLinkWithAPasswordInItsAddressIsRecognised() {
        let desk = Desk()
        let link = joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "example.com", "/sample")
        desk.copy(item: [utf8: Data("A made-up page".utf8), "public.url": Data(link.utf8)])
        #expect(desk.entries[0].secret == .credentialsURL)
        #expect(!shows(desk.everythingShown(of: desk.entries[0]), anythingOf: "A made-up page"))
        #expect(!desk.everythingShown(of: desk.entries[0]).contains("example.com"))
    }

    /// Text from a password manager that comes without the mark of a secret is hidden.
    /// With the mark it is not kept at all, as ever.
    @Test func textFromAPasswordManagerIsHiddenAndMarkedCopiesAreNotKept() {
        let desk = Desk()
        desk.copy("madeupword", in: "com.1password.1password")
        #expect(desk.entries.count == 1)
        #expect(desk.entries[0].secret == .password)
        #expect(desk.entries[0].isHidden)
        #expect(desk.model.details.text(for: desk.entries[0], now: desk.time).detail == "Password, 10 characters · 1Password · just now")

        desk.copy(item: [utf8: Data("anothermadeupword".utf8), "org.nspasteboard.ConcealedType": Data()], in: "com.1password.1password")
        #expect(desk.entries.count == 1)
        #expect(desk.log.last == "not kept: marked concealed")
    }

    /// The log says that an entry is hidden, and nothing of it or of what it was
    /// recognised as.
    @Test func theLogSaysHiddenAndNothingMore() {
        let desk = Desk()
        desk.copy(token, in: "com.apple.Terminal")
        desk.copy(setting)
        #expect(desk.log.contains { $0.hasPrefix("kept text, 40 bytes, hidden;") })
        let log = desk.log.joined(separator: "\n")
        #expect(!shows(log, anythingOf: token))
        #expect(!shows(log, anythingOf: "m4de-Up-w0rd"))
        #expect(!log.lowercased().contains("access token"))
        #expect(!log.lowercased().contains("password"))
        #expect(!log.contains("Terminal"))
    }
}

// MARK: - On the screen

@MainActor
@Suite struct ClipboardHiddenRowTests {
    /// Nothing a row shows or reads out holds a character of the credential.
    @Test(arguments: [token, apiKey, address, setting])
    func aHiddenRowShowsNothingOfWhatItHides(_ secret: String) {
        let desk = Desk()
        desk.copy(secret, in: "com.apple.Terminal")
        let entry = desk.entries[0]
        let row = desk.model.details.row(for: entry)
        #expect(row.summary.flavor == .hidden)
        #expect(row.title == "••••••••••••")
        #expect(row.fileIcon == nil)
        // The name of a setting can share letters with the word for its kind, as
        // DB_PASSWORD does with "Password"; what must not show is its value, and
        // that it was a setting at all.
        let value = secret.split(separator: "=", maxSplits: 1).last.map(String.init) ?? secret
        #expect(!shows(desk.everythingShown(of: entry), anythingOf: value))
        #expect(!desk.everythingShown(of: entry).contains("DB_"))
        #expect(!desk.everythingShown(of: entry).contains("="))
        #expect(!desk.everythingShown(of: entry).contains("example.com"))
        #expect(!desk.everythingShown(of: entry).contains("made-up-user"))
    }

    @Test func aHiddenRowSaysWhatKindHowMuchWhereFromAndWhen() {
        let desk = Desk()
        desk.copy(token, in: "com.apple.Terminal")
        desk.copy(address, in: "com.apple.Safari")
        desk.time += 180
        let text = desk.entries.map { desk.model.details.text(for: $0, now: desk.time) }
        #expect(text.map(\.title) == ["••••••••••••", "••••••••••••"])
        #expect(text[0].detail == "Credentials URL, \(address.count) characters · Safari · 3 minutes ago")
        #expect(text[1].detail == "Access token, 40 characters · Terminal · 3 minutes ago")
    }

    /// A hidden address does not make a shown link say more of its own address.
    @Test func hiddenAddressesDoNotChangeTheRowsOfOtherLinks() {
        let desk = Desk()
        desk.copy("https://db.example.com/sample")
        desk.copy(joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "db.example.com", "/sample"))
        #expect(desk.model.details.row(for: desk.entries[1]).title == "db.example.com › sample")
        #expect(desk.model.details.row(for: desk.entries[0]).title == "••••••••••••")
    }

    /// The row is drawn with a lock and dots, in a window that is never shown. This
    /// checks that drawing such a list works; what it looks like is in the drawing.
    @Test func aListWithHiddenRowsIsDrawn() throws {
        let desk = Desk()
        desk.copy("made-up words")
        desk.copy(token)
        desk.model.prepare()
        let view = NSHostingView(rootView: ClipboardHistoryView(model: desk.model, thumbnails: ClipboardThumbnails(), opaqueBackground: true, now: desk.time))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: ClipboardHistoryView.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(bitmap.pixelsWide >= Int(ClipboardHistoryView.size.width))
    }
}

// MARK: - Searching

@MainActor
@Suite struct ClipboardHiddenSearchTests {
    private func desk() -> Desk {
        let desk = Desk()
        desk.copy("made-up words about a secret garden", in: "com.apple.Notes")
        desk.copy(token, in: "com.apple.Terminal")
        desk.copy(address, in: "com.apple.Safari")
        desk.copy("https://db.example.com/docs", in: "com.apple.Safari")
        desk.model.prepare()
        return desk
    }

    /// Typing any part of a hidden credential finds nothing of it.
    @Test func whatAHiddenEntryHoldsIsNeverMatched() {
        let desk = desk()
        for query in [String(token.prefix(8)), String(token.suffix(8)), "ghp", String(token.dropFirst(10).prefix(6)), "m4de-Up", "made-up-user", "postgres", "sample"] {
            desk.type(query)
            #expect(!desk.model.visible.contains { $0.isHidden }, "\(query)")
            desk.model.perform(.escape)
        }
        // The host of a hidden address finds the link that is shown, and only that.
        desk.type("db.example.com")
        #expect(desk.model.visible.map(\.text) == ["https://db.example.com/docs"])
    }

    /// A hidden entry is found by what it is: the words for it, its kind, its app.
    @Test func aHiddenEntryIsFoundByWhatItIs() {
        let desk = desk()
        desk.type("credential")
        #expect(desk.model.visible.map(\.secret) == [.credentialsURL, .accessToken])
        desk.model.perform(.escape)

        desk.type("access token")
        #expect(desk.model.visible.map(\.secret) == [.accessToken])
        desk.model.perform(.escape)

        desk.type("credentials url")
        #expect(desk.model.visible.map(\.secret) == [.credentialsURL])
        desk.model.perform(.escape)

        // "secret" finds the hidden ones and the text that has the word in it.
        desk.type("secret")
        #expect(desk.model.visible.count == 3)
        desk.model.perform(.escape)

        desk.type("terminal")
        #expect(desk.model.visible.map(\.secret) == [.accessToken])
        desk.model.perform(.escape)

        desk.type("hidden safari")
        #expect(desk.model.visible.map(\.secret) == [.credentialsURL])
    }
}

// MARK: - Pasting and keeping

@MainActor
@Suite struct ClipboardHiddenPasteTests {
    /// Return pastes the real thing, with every format it was copied in.
    @Test func returnPastesWhatIsHiddenWhole() {
        let desk = Desk()
        desk.copy(item: [utf8: Data(token.utf8), "public.rtf": Data("{\\rtf1 made-up}".utf8)])
        desk.copy("made-up words")
        desk.model.prepare()
        desk.model.perform(.move(.down))
        #expect(desk.model.selectedEntry?.isHidden == true)
        desk.model.perform(.paste)
        #expect(desk.pasteboard.string(forType: .string) == token)
        #expect(desk.onPasteboard == ["public.rtf", utf8])
        #expect(desk.steps == ["close", "paste"])
        // Used again it is at the top, and still hidden.
        #expect(desk.entries[0].text == token)
        #expect(desk.entries[0].isHidden)
    }

    @Test func shiftReturnPastesItsTextAlone() {
        let desk = Desk()
        desk.copy(item: [utf8: Data(apiKey.utf8), "public.html": Data("<b>made-up</b>".utf8)])
        desk.model.prepare()
        desk.model.perform(.pastePlain)
        #expect(desk.onPasteboard == [utf8])
        #expect(desk.pasteboard.string(forType: .string) == apiKey)
        #expect(desk.entries[0].isHidden)
    }

    @Test func aNumberAndAClickPasteItToo() {
        let desk = Desk()
        desk.copy(token)
        desk.copy(setting)
        desk.copy("made-up words")
        desk.model.prepare()
        desk.model.perform(.pasteRow(3))
        #expect(desk.pasteboard.string(forType: .string) == token)

        desk.model.prepare()
        // A click on a row pastes that row.
        desk.model.paste(desk.entry(setting))
        #expect(desk.pasteboard.string(forType: .string) == setting)
        #expect(desk.steps == ["close", "paste", "close", "paste"])
    }

    /// What Cutter puts on the clipboard to paste is not taken for a new copy, so a
    /// pasted credential does not come back as a second entry.
    @Test func aPastedCredentialIsNotRecordedAgain() {
        let desk = Desk()
        desk.copy(token)
        desk.model.prepare()
        desk.model.perform(.paste)
        desk.look()
        #expect(desk.entries.count == 1)
    }

    @Test func aHiddenEntryIsPinnedRemovedAndClearedLikeAnyOther() {
        let desk = Desk()
        desk.copy(token)
        desk.copy(apiKey)
        desk.copy("made-up words")
        desk.model.prepare()
        desk.model.perform(.move(.down))
        desk.model.perform(.togglePin)
        #expect(desk.entries[0].text == apiKey)
        #expect(desk.entries[0].isPinned)
        #expect(desk.entries[0].isHidden)
        #expect(desk.model.details.row(for: desk.entries[0]).summary.flavor == .hidden)

        // Clearing keeps the pin and lets go of everything made of the rest.
        desk.model.perform(.clear)
        #expect(desk.entries.map(\.text) == [apiKey])
        #expect(desk.recorder.facts.count == 1)
        #expect(desk.model.details.counts.entries == 1)
        #expect(desk.forgotten.last?.count == 2)

        desk.model.perform(.remove)
        #expect(desk.entries.isEmpty)
        #expect(desk.recorder.facts.isEmpty)
        #expect(desk.model.details.counts.entries == 0)
        #expect(desk.model.details.counts.apps == 0)
    }
}

// MARK: - The preview

@MainActor
@Suite struct ClipboardHiddenPreviewTests {
    private func desk() -> Desk {
        let desk = Desk()
        desk.copy("made-up words")
        desk.copy(token, in: "com.apple.Terminal")
        desk.copy(apiKey)
        desk.model.prepare()
        return desk
    }

    private func text(of preview: ClipboardPreview?) -> String? {
        if case .text(let text, _, _) = preview?.content {
            return text
        }
        return nil
    }

    /// Space on a hidden entry opens the preview without showing it.
    @Test func thePreviewOfAHiddenEntryOpensHidden() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        let preview = desk.model.preview
        #expect(preview?.isOfHiddenEntry == true)
        #expect(preview?.isRevealed == false)
        #expect(preview?.content == .hidden(kind: "API key", amount: "\(apiKey.count) characters"))
        #expect(preview?.title == "API key")
        #expect(preview?.kind == "\(apiKey.count) characters")
        #expect(preview?.needsPicture == false)
        // Nothing of it is in the preview.
        #expect(text(of: preview) == nil)
        #expect(!shows([preview?.title, preview?.kind].compactMap { $0 }.joined(separator: " "), anythingOf: apiKey))
    }

    /// ⌘R, or the button, shows it; again hides it.
    @Test func itIsShownOnlyWhenAskedAndHiddenAgainWhenAsked() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        #expect(desk.model.command(for: keyDown(15, "r", [.command])) == .toggleReveal)
        desk.model.perform(.toggleReveal)
        #expect(desk.model.preview?.isRevealed == true)
        #expect(text(of: desk.model.preview) == apiKey)
        // Shown as text in a typeface of one width, whatever it looks like.
        if case .text(_, let isCode, _) = desk.model.preview?.content {
            #expect(isCode)
        }
        // The title still says what it is, not what it holds.
        #expect(desk.model.preview?.title == "API key")

        desk.model.perform(.toggleReveal)
        #expect(desk.model.preview?.isRevealed == false)
        #expect(text(of: desk.model.preview) == nil)
    }

    /// Moving to another entry, closing the preview and closing the panel each end
    /// the showing: the next preview of it opens hidden.
    @Test func whatWasRevealedIsHiddenAgainWhenThePreviewMovesOnOrCloses() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        desk.model.perform(.toggleReveal)

        // Down to the other credential, and back.
        desk.model.perform(.move(.down))
        #expect(desk.model.preview?.isRevealed == false)
        #expect(desk.model.preview?.title == "Access token")
        desk.model.perform(.move(.up))
        #expect(desk.model.preview?.isRevealed == false)
        #expect(text(of: desk.model.preview) == nil)

        // Space closes; Space again opens hidden.
        desk.model.perform(.toggleReveal)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview == nil)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.isRevealed == false)

        // Escape closes; the panel closing closes.
        desk.model.perform(.toggleReveal)
        desk.model.perform(.escape)
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.isRevealed == false)
        desk.model.perform(.toggleReveal)
        desk.model.panelClosed()
        #expect(desk.model.preview == nil)
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.isRevealed == false)
    }

    /// A copy that arrives while a credential is shown does not hide it, and does not
    /// show another one.
    @Test func aNewCopyLeavesThePreviewAsItIs() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        desk.model.perform(.toggleReveal)
        desk.copy("something else")
        #expect(desk.model.preview?.isRevealed == true)
        #expect(text(of: desk.model.preview) == apiKey)
    }

    /// ⌘R means nothing outside the preview, and nothing for an entry that is shown anyway.
    @Test func revealingIsForHiddenEntriesInThePreviewOnly() {
        let desk = desk()
        #expect(desk.model.command(for: keyDown(15, "r", [.command])) == nil)
        desk.model.perform(.toggleReveal)
        #expect(desk.model.preview == nil)

        desk.model.perform(.move(.last))
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.isOfHiddenEntry == false)
        desk.model.perform(.toggleReveal)
        #expect(text(of: desk.model.preview) == "made-up words")
        #expect(desk.model.preview?.isRevealed == false)
    }

    /// ⌘A in a preview that shows nothing selects nothing; Return pastes the real thing.
    @Test func selectingAllAndPastingFromAHiddenPreview() {
        let desk = desk()
        desk.model.perform(.togglePreview)
        desk.model.perform(.selectAll)
        #expect(desk.model.preview?.textIsSelected == false)
        #expect(desk.model.preview?.isRevealed == false)
        desk.model.perform(.paste)
        #expect(desk.pasteboard.string(forType: .string) == apiKey)
    }

    /// The preview is drawn hidden and revealed, in a window that is never shown.
    @Test func bothStatesOfThePreviewAreDrawn() throws {
        let desk = desk()
        desk.model.perform(.togglePreview)
        for _ in 0..<2 {
            let view = NSHostingView(rootView: ClipboardHistoryView(model: desk.model, thumbnails: ClipboardThumbnails(), opaqueBackground: true, now: desk.time))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: ClipboardHistoryView.size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            window.contentView = nil
            desk.model.perform(.toggleReveal)
        }
    }
}

// MARK: - The user's own word

@MainActor
@Suite struct ClipboardHideByHandTests {
    /// "Hide as Credential" on an ordinary entry hides it everywhere a credential is.
    @Test func anOrdinaryEntryCanBeHidden() {
        let desk = Desk()
        desk.copy("a made-up note about a surprise party", in: "com.apple.Notes")
        desk.copy("another note")
        desk.model.prepare()
        let note = desk.entry("a made-up note about a surprise party")
        #expect(desk.model.details.row(for: note).title == "a made-up note about a surprise party")

        desk.model.toggleHidden(note)
        let hidden = desk.entry("a made-up note about a surprise party")
        #expect(hidden.isHidden)
        #expect(hidden.isHiddenByUser == true)
        #expect(hidden.secret == nil)
        #expect(desk.model.details.text(for: hidden, now: desk.time).title == "••••••••••••")
        #expect(desk.model.details.text(for: hidden, now: desk.time).detail.hasPrefix("Secret, 37 characters · Notes"))
        #expect(!shows(desk.everythingShown(of: hidden), anythingOf: "surprise party"))
        #expect(desk.log.last == "one entry hidden by hand")

        // It is no longer found by what it holds.
        desk.type("surprise")
        #expect(desk.model.visible.isEmpty)
        desk.model.perform(.escape)
        desk.type("secret")
        #expect(desk.model.visible.map(\.id) == [hidden.id])
        // And pastes as ever.
        desk.model.perform(.paste)
        #expect(desk.pasteboard.string(forType: .string) == "a made-up note about a surprise party")
    }

    /// "Show Normally" on a recognised credential shows and searches it like any text.
    @Test func aCredentialCanBeShownNormally() {
        let desk = Desk()
        desk.copy(token, in: "com.apple.Terminal")
        desk.model.prepare()
        desk.model.toggleHidden(desk.entries[0])
        let shown = desk.entries[0]
        #expect(!shown.isHidden)
        #expect(shown.isHiddenByUser == false)
        // It is still known to have been recognised.
        #expect(shown.secret == .accessToken)
        #expect(desk.model.details.row(for: shown).title == token)
        #expect(desk.model.details.row(for: shown).summary.flavor == .text)
        #expect(desk.log.last == "one entry shown by hand")
        desk.type("ghp")
        #expect(desk.model.visible.count == 1)

        // And hidden again.
        desk.model.perform(.escape)
        desk.model.toggleHidden(shown)
        #expect(desk.entries[0].isHidden)
        #expect(desk.model.details.row(for: desk.entries[0]).title == "••••••••••••")
        desk.type("ghp")
        #expect(desk.model.visible.isEmpty)
    }

    /// Working out the other way of describing the entry reads it, so it is handed
    /// off like a new copy is; the entry changes when that is done.
    @Test func theChangeIsWorkedOutOffTheMainThread() {
        let desk = Desk()
        desk.copy("a made-up note")
        desk.holdsWork = true
        desk.model.toggleHidden(desk.entries[0])
        #expect(!desk.entries[0].isHidden)
        #expect(desk.heldWork.count == 1)
        desk.doHeldWork()
        #expect(desk.entries[0].isHidden)
        #expect(desk.recorder.facts[desk.entries[0].id]?.digest.readings.first?.flavor == .hidden)

        // An entry removed meanwhile is simply gone.
        desk.model.toggleHidden(desk.entries[0])
        desk.recorder.remove(desk.entries[0].id)
        desk.doHeldWork()
        #expect(desk.entries.isEmpty)
        #expect(desk.recorder.facts.isEmpty)
    }

    /// Copied again, an entry keeps what the user said about it.
    @Test func theUsersWordOutlastsARepeatedCopy() {
        let desk = Desk()
        desk.copy(token)
        desk.copy("a made-up note")
        desk.model.toggleHidden(desk.entry(token))
        desk.model.toggleHidden(desk.entry("a made-up note"))
        desk.copy(token)
        desk.copy("a made-up note")
        #expect(desk.entries.count == 2)
        #expect(desk.entry(token).isHidden == false)
        #expect(desk.entry("a made-up note").isHidden == true)
        #expect(desk.model.details.row(for: desk.entry("a made-up note")).title == "••••••••••••")
    }

    /// A picture, a colour and files can be hidden too: a lock stands for each, and
    /// neither the picture nor its size, the colour, the file's name or its icon shows.
    @Test func picturesColoursAndFilesHideBehindTheSameLock() throws {
        let desk = Desk()
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        desk.copy(item: ["public.png": try #require(bitmap.representation(using: .png, properties: [:]))])
        desk.copy("#FF9F0A")
        desk.pasteboard.clearContents()
        desk.pasteboard.writeObjects([URL(fileURLWithPath: "/Volumes/Sample/Payroll.pdf") as NSURL])
        desk.look()
        #expect(desk.iconLookups == 1)
        desk.entries.forEach { desk.model.toggleHidden($0) }

        let rows = desk.entries.map { desk.model.details.row(for: $0) }
        #expect(rows.map(\.summary.flavor) == [.hidden, .hidden, .hidden])
        #expect(rows.map(\.title) == Array(repeating: "••••••••••••", count: 3))
        #expect(rows.map(\.kind) == ["Secret, 1 file", "Secret, 7 characters", "Secret, a picture"])
        #expect(rows.allSatisfy { $0.fileIcon == nil })
        #expect(!rows.map(\.searchText).joined().contains("payroll"))
        #expect(!rows.map(\.searchText).joined().contains("ff9f0a"))
        // Not even the size of the hidden picture is kept.
        #expect(desk.recorder.facts[desk.entries[2].id]?.pixelSize == nil)

        // The preview of each opens hidden, and shows what it is when asked.
        desk.model.prepare()
        desk.model.show(desk.entries[2])
        #expect(desk.model.preview?.content == .hidden(kind: "Secret", amount: "a picture"))
        desk.model.perform(.toggleReveal)
        #expect(desk.model.preview?.content == .picture)
        #expect(desk.model.preview?.needsPicture == true)
        desk.model.show(desk.entries[0])
        desk.model.perform(.toggleReveal)
        #expect(desk.model.preview?.content == .files(["/Volumes/Sample/Payroll.pdf"]))
    }

    /// Hiding or showing the entry a preview is open on starts the preview over.
    @Test func hidingAnEntryWhileItIsPreviewedHidesThePreview() {
        let desk = Desk()
        desk.copy("a made-up note")
        desk.model.prepare()
        desk.model.perform(.togglePreview)
        #expect(desk.model.preview?.isOfHiddenEntry == false)
        desk.model.toggleHidden(desk.entries[0])
        #expect(desk.model.preview?.isOfHiddenEntry == true)
        #expect(desk.model.preview?.isRevealed == false)
        #expect(desk.model.preview?.content == .hidden(kind: "Secret", amount: "14 characters"))
    }
}
