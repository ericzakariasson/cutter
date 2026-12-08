import AppKit
import Testing

@testable import Cutter
import CutterCore

// Every test here copies made-up content to a pasteboard of its own, with a name no one
// else has. None reads or writes the general pasteboard, the user's clipboard.

/// Hands data over only when it is asked for, as apps do for what they copy, and keeps
/// count: what was never asked for was never read.
private final class LazyCopy: NSObject, NSPasteboardItemDataProvider {
    let values: [String: Data]
    private(set) var requests: [String] = []
    var onRequest: (() -> Void)?

    init(_ values: [String: Data]) {
        self.values = values
    }

    func put(on pasteboard: NSPasteboard, alsoOffering marks: [String] = []) {
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: values.keys.sorted().map { NSPasteboard.PasteboardType($0) })
        for mark in marks {
            item.setData(Data(), forType: NSPasteboard.PasteboardType(mark))
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        requests.append(type.rawValue)
        onRequest?()
        if let data = values[type.rawValue] {
            item.setData(data, forType: type)
        }
    }
}

/// A recorder on a pasteboard of the test's own.
private final class Copies {
    let pasteboard = NSPasteboard.withUniqueName()
    var access = ClipboardAccess.allowed
    var time = Date(timeIntervalSinceReferenceDate: 1_000)
    var frontApp: String?
    var log: [String] = []
    private(set) var recorder: ClipboardRecorder!

    init(limits: ClipboardHistory.Limits = .init(), holding text: String? = nil) {
        if let text {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        var environment = ClipboardRecorder.Environment()
        environment.access = { [unowned self] _ in access }
        environment.now = { [unowned self] in time }
        environment.frontApp = { [unowned self] in frontApp }
        environment.log = { [unowned self] in log.append($0) }
        environment.home = "/Users/sample"
        // What the recorder does off the main thread happens here at once, unless a
        // test holds it back to see what happens meanwhile.
        environment.inBackground = { [unowned self] work in
            if holdsWork {
                heldWork.append(work)
            } else {
                work()
            }
        }
        environment.onMain = { $0() }
        recorder = ClipboardRecorder(pasteboard: pasteboard, limits: limits, environment: environment)
    }

    /// Work the recorder handed off and that has not been done yet.
    var holdsWork = false
    var heldWork: [() -> Void] = []

    func doHeldWork() {
        let work = heldWork
        heldWork = []
        work.forEach { $0() }
    }

    deinit {
        pasteboard.releaseGlobally()
    }

    var texts: [String?] {
        recorder.history.entries.map(\.text)
    }

    func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        look()
    }

    func look() {
        time += 1
        recorder.check()
    }
}

private func picture(width: Int, height: Int, as type: NSBitmapImageRep.FileType) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ))
    return try #require(bitmap.representation(using: type, properties: [:]))
}

private let utf8 = "public.utf8-plain-text"

@MainActor
@Suite struct ClipboardReaderTests {
    private let now = Date(timeIntervalSinceReferenceDate: 5_000)

    private func read(_ write: (NSPasteboard) -> Void) -> ClipboardReader.Outcome {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        write(pasteboard)
        return ClipboardReader.read(pasteboard, at: now)
    }

    private func entry(_ outcome: ClipboardReader.Outcome) throws -> ClipboardEntry {
        guard case .entry(let entry) = outcome else {
            Issue.record("expected an entry, got \(outcome)")
            throw CancellationError()
        }
        return entry
    }

    @Test func copiedTextBecomesATextEntry() throws {
        let entry = try entry(read { $0.setString("made-up text", forType: .string) })
        #expect(entry.kind == .text)
        #expect(entry.text == "made-up text")
        #expect(entry.date == now)
        #expect(entry.byteCount == 12)
    }

    /// Formatting is kept with the text; formats private to an app are not even read.
    @Test func richTextKeepsItsFormattingAndNothingPrivateIsRead() throws {
        let copy = LazyCopy([
            utf8: Data("made-up".utf8),
            "public.rtf": Data("{\\rtf1 made-up}".utf8),
            "public.html": Data("<b>made-up</b>".utf8),
            "com.example.private": Data("private".utf8),
        ])
        let entry = try entry(read { copy.put(on: $0) })
        #expect(entry.items.count == 1)
        #expect(entry.items[0].map(\.type) == [utf8, "public.rtf", "public.html"])
        #expect(Set(copy.requests) == [utf8, "public.rtf", "public.html"])
    }

    /// A copied link can carry its address and its own name beside the text.
    @Test func aLinkKeepsItsAddressAndItsName() throws {
        let copy = LazyCopy([
            utf8: Data("https://example.com/a".utf8),
            "public.url": Data("https://example.com/a".utf8),
            "public.url-name": Data("A made-up page".utf8),
        ])
        let entry = try entry(read { copy.put(on: $0) })
        #expect(entry.kind == .text)
        #expect(entry.items[0].map(\.type) == [utf8, "public.url", "public.url-name"])
        #expect(entry.string(of: "public.url-name") == "A made-up page")
    }

    @Test func aPictureBecomesAnImageEntry() throws {
        let png = try picture(width: 60, height: 40, as: .png)
        let entry = try entry(read { $0.setData(png, forType: .png) })
        #expect(entry.kind == .image)
        #expect(entry.image == .init(type: "public.png", data: png))
        #expect(entry.text == nil)
    }

    /// A TIFF is kept as a PNG, which is smaller and loses nothing.
    @Test func aTIFFIsKeptAsASmallerPNGOfTheSamePicture() throws {
        let tiff = try picture(width: 200, height: 120, as: .tiff)
        let entry = try entry(read { $0.setData(tiff, forType: .tiff) })
        let kept = try #require(entry.image)
        #expect(kept.type == "public.png")
        #expect(kept.data.count < tiff.count)
        let size = try #require(ClipboardThumbnails.pixelSize(of: kept.data))
        #expect(size.width == 200)
        #expect(size.height == 120)
    }

    @Test func somethingThatOnlyCallsItselfATIFFIsKeptAsItIs() {
        let odd = ClipboardEntry.Representation(type: "public.tiff", data: Data("not a picture".utf8))
        #expect(ClipboardReader.compact(odd) == odd)
    }

    @Test func copiedFilesBecomeAFilesEntry() throws {
        let files = [URL(fileURLWithPath: "/tmp/made-up/One.txt"), URL(fileURLWithPath: "/tmp/made-up/Two words.pdf")]
        let entry = try entry(read { $0.writeObjects(files as [NSURL]) })
        #expect(entry.kind == .files)
        #expect(entry.fileURLs.map(\.path) == files.map(\.path))
        #expect(entry.items.allSatisfy { $0.map(\.type) == ["public.file-url"] })
    }

    /// What a password manager marks is never kept, and never even read: only the
    /// marks are looked at.
    @Test(arguments: [
        ("org.nspasteboard.ConcealedType", ClipboardRules.Mark.concealed),
        ("org.nspasteboard.TransientType", .transient),
        ("org.nspasteboard.AutoGeneratedType", .autoGenerated),
        ("com.agilebits.onepassword", .concealed),
    ])
    func aMarkedCopyIsLeftUnread(type: String, mark: ClipboardRules.Mark) {
        let secret = LazyCopy([utf8: Data("a made-up secret".utf8)])
        let outcome = read { secret.put(on: $0, alsoOffering: [type]) }
        #expect(outcome == .marked(mark))
        #expect(secret.requests.isEmpty)
    }

    /// A copy made on another device would have to be fetched from it to be read.
    @Test func aCopyFromAnotherDeviceIsLeftUnread() {
        let remote = LazyCopy([utf8: Data("copied on a made-up phone".utf8)])
        #expect(read { remote.put(on: $0, alsoOffering: ["com.apple.is-remote-clipboard"]) } == .fromAnotherDevice)
        #expect(remote.requests.isEmpty)
    }

    @Test func aCopyInFormatsCutterDoesNotKeepIsLeftUnread() {
        let copy = LazyCopy(["com.example.private": Data("private".utf8), "com.example.other": Data("other".utf8)])
        #expect(read { copy.put(on: $0) } == .nothingToKeep(formats: 2))
        #expect(copy.requests.isEmpty)
    }

    @Test func anEmptyPasteboardAndEmptyTextGiveNothing() {
        #expect(read { _ in } == .empty)
        #expect(read { $0.setString("", forType: .string) } == .empty)
    }

    /// Put back, an entry is what it was when it was copied.
    @Test func anEntryPutBackReadsAsTheSameEntry() throws {
        let copy = LazyCopy([utf8: Data("made-up".utf8), "public.rtf": Data("{\\rtf1 made-up}".utf8)])
        let original = try entry(read { copy.put(on: $0) })

        let other = NSPasteboard.withUniqueName()
        defer { other.releaseGlobally() }
        let before = other.changeCount
        let after = ClipboardWriter.write(original, to: other)
        #expect(after > before)
        #expect(after == other.changeCount)
        let again = try entry(ClipboardReader.read(other, at: now))
        #expect(again.hasSameContent(as: original))
        #expect(other.string(forType: .string) == "made-up")
    }

    @Test func aFilesEntryPutBackGivesTheSameFiles() throws {
        let files = [URL(fileURLWithPath: "/tmp/made-up/One.txt"), URL(fileURLWithPath: "/tmp/made-up/Two.txt")]
        let original = try entry(read { $0.writeObjects(files as [NSURL]) })
        let other = NSPasteboard.withUniqueName()
        defer { other.releaseGlobally() }
        ClipboardWriter.write(original, to: other)
        let urls = other.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(urls?.map(\.path) == files.map(\.path))
    }
}

@MainActor
@Suite struct ClipboardRecorderTests {
    /// Cutter remembers what is copied while it runs, not what was copied before.
    @Test func whatIsOnTheClipboardAtTheStartIsNotRead() {
        let copies = Copies(holding: "copied before Cutter looked")
        copies.look()
        #expect(copies.recorder.history.entries.isEmpty)
    }

    @Test func copiesAreKeptNewestFirst() {
        let copies = Copies()
        copies.copy("one")
        copies.copy("two")
        copies.copy("three")
        #expect(copies.texts == ["three", "two", "one"])
        #expect(copies.recorder.history.entries.map(\.date.timeIntervalSinceReferenceDate) == [1_003, 1_002, 1_001])
    }

    @Test func aRepeatedCopyMovesToTheTop() {
        let copies = Copies()
        copies.copy("one")
        copies.copy("two")
        copies.copy("one")
        #expect(copies.texts == ["one", "two"])
    }

    /// Looking again reads nothing while nothing new was copied.
    @Test func theClipboardIsReadOncePerCopy() {
        let copies = Copies()
        let copy = LazyCopy([utf8: Data("made-up".utf8)])
        copy.put(on: copies.pasteboard)
        copies.look()
        copies.look()
        copies.look()
        #expect(copy.requests == [utf8])
        #expect(copies.texts == ["made-up"])
    }

    /// While macOS would ask before every read, Cutter reads nothing: not when macOS
    /// has never asked, not when it asks each time, not when it is set to refuse.
    @Test(arguments: [ClipboardAccess.asks(listed: false), .asks(listed: true), .denied])
    func nothingIsReadWhileMacOSDoesNotAllowIt(access: ClipboardAccess) {
        let copies = Copies()
        copies.access = access
        let copy = LazyCopy([utf8: Data("made-up".utf8)])
        copy.put(on: copies.pasteboard)
        copies.look()
        copy.put(on: copies.pasteboard)
        copies.look()

        #expect(copy.requests.isEmpty)
        #expect(copies.recorder.history.entries.isEmpty)
        #expect(copies.recorder.access == access)
        #expect(copies.recorder.copiesNotRead == 2)
    }

    /// Once allowed, Cutter keeps what is copied from then on. What was copied while it
    /// was not allowed stays unread.
    @Test func recordingBeginsWithTheFirstCopyAfterItIsAllowed() {
        let copies = Copies()
        copies.access = .asks(listed: true)
        let missed = LazyCopy([utf8: Data("copied while not allowed".utf8)])
        missed.put(on: copies.pasteboard)
        copies.look()

        copies.access = .allowed
        copies.look()
        #expect(missed.requests.isEmpty)
        #expect(copies.recorder.history.entries.isEmpty)

        copies.copy("copied once allowed")
        #expect(copies.texts == ["copied once allowed"])
        #expect(copies.recorder.access == .allowed)
    }

    // MARK: Where a copy came from

    /// The app in front when the copy is seen is taken to be where it came from.
    @Test func theAppInFrontIsKeptWithTheEntry() {
        let copies = Copies()
        copies.frontApp = "com.apple.Safari"
        copies.copy("one")
        copies.frontApp = "com.apple.Notes"
        copies.copy("two")
        copies.frontApp = nil
        copies.copy("three")
        #expect(copies.recorder.history.entries.map(\.source) == [nil, "com.apple.Notes", "com.apple.Safari"])
    }

    /// An app can say on the copy which app it is from; that counts before the guess.
    @Test func aCopyThatNamesItsSourceIsBelieved() {
        let copies = Copies()
        copies.frontApp = "com.apple.finder"
        let item = NSPasteboardItem()
        item.setString("made-up", forType: .string)
        item.setString("com.apple.TextEdit", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        copies.pasteboard.clearContents()
        copies.pasteboard.writeObjects([item])
        copies.look()
        #expect(copies.recorder.history.entries.first?.source == "com.apple.TextEdit")
        // The mark is read for what it says and is not kept as part of the copy.
        #expect(copies.recorder.history.entries.first?.items == [[.init(type: utf8, data: Data("made-up".utf8))]])
    }

    /// Copied again in another app, the entry moves to the top and says where it was
    /// copied last.
    @Test func aRepeatedCopySaysWhereItWasCopiedLast() {
        let copies = Copies()
        copies.frontApp = "com.apple.Safari"
        copies.copy("same")
        copies.frontApp = "com.apple.Notes"
        copies.copy("same")
        #expect(copies.recorder.history.entries.map(\.source) == ["com.apple.Notes"])
    }

    /// Where a copy came from stays with the entry, in memory. It is not logged.
    @Test func theSourceAppIsNotLogged() {
        let copies = Copies()
        copies.frontApp = "com.apple.Safari"
        copies.copy("made-up")
        copies.copy("made-up")
        copies.recorder.clear()
        #expect(!copies.log.isEmpty)
        for line in copies.log {
            #expect(!line.contains("Safari"))
            #expect(!line.contains("com.apple"))
        }
    }

    @Test func aMarkedCopyIsNotKeptAndTheNextOneIs() {
        let copies = Copies()
        let secret = LazyCopy([utf8: Data("a made-up secret".utf8)])
        secret.put(on: copies.pasteboard, alsoOffering: ["org.nspasteboard.ConcealedType"])
        copies.look()
        #expect(copies.recorder.history.entries.isEmpty)
        #expect(secret.requests.isEmpty)

        copies.copy("not a secret")
        #expect(copies.texts == ["not a secret"])
    }

    /// Putting an entry back is Cutter's own doing, not a new copy: it is not kept a
    /// second time, and it comes to the top.
    @Test func anEntryPutBackIsOnTheClipboardAndAtTheTopOnce() throws {
        let copies = Copies()
        copies.copy("one")
        copies.copy("two")
        copies.copy("three")
        let one = try #require(copies.recorder.history.entries.last)

        copies.time += 10
        copies.recorder.put(one)
        #expect(copies.pasteboard.string(forType: .string) == "one")
        #expect(copies.texts == ["one", "three", "two"])

        copies.look()
        copies.look()
        #expect(copies.texts == ["one", "three", "two"])
        #expect(copies.recorder.history.entries[0].id == one.id)
    }

    @Test func aCopyOverTheLimitIsNotKept() {
        let copies = Copies(limits: .init(entries: 10, bytesPerEntry: 10, bytesInAll: 1_000))
        copies.copy("short")
        copies.copy("far too long to be kept")
        #expect(copies.texts == ["short"])
    }

    @Test func theHistoryKeepsToItsLimit() {
        let copies = Copies(limits: .init(entries: 3))
        for index in 1...6 {
            copies.copy("copy \(index)")
        }
        #expect(copies.texts == ["copy 6", "copy 5", "copy 4"])
    }

    @Test func entriesCanBeRemovedAndTheHistoryCleared() throws {
        let copies = Copies()
        copies.copy("one")
        copies.copy("two")
        copies.recorder.remove(try #require(copies.recorder.history.entries.first).id)
        #expect(copies.texts == ["one"])
        copies.recorder.clear()
        #expect(copies.recorder.history.entries.isEmpty)
        // Clearing forgets the history, not what is on the clipboard.
        #expect(copies.pasteboard.string(forType: .string) == "two")
    }

    /// macOS says it will ask, the user tells Cutter to go ahead, and macOS does ask:
    /// from then on it asks each time, so Cutter goes back to reading nothing.
    @Test func afterMacOSHasAskedOnceCutterHoldsOffAgain() {
        let copies = Copies()
        copies.access = .asks(listed: false)
        let copy = LazyCopy([utf8: Data("made-up".utf8)])
        // Reading is what makes macOS ask, and asking is what changes the setting.
        copy.onRequest = { copies.access = .asks(listed: true) }
        copy.put(on: copies.pasteboard)
        copies.look()
        #expect(copy.requests.isEmpty)

        copies.recorder.askMacOS()
        #expect(copy.requests == [utf8])
        #expect(copies.recorder.access == .asks(listed: true))

        let next = LazyCopy([utf8: Data("the next copy".utf8)])
        next.put(on: copies.pasteboard)
        copies.look()
        #expect(next.requests.isEmpty)
    }

    /// On a macOS that says it will ask and then does not, the one read shows it, and
    /// Cutter records from then on.
    @Test func whenMacOSDoesNotAskAfterAllCutterRecords() {
        let copies = Copies()
        copies.access = .asks(listed: false)
        copies.copy("on the clipboard when asked")
        #expect(copies.recorder.history.entries.isEmpty)

        copies.recorder.askMacOS()
        #expect(copies.recorder.access == .allowed)
        #expect(copies.texts == ["on the clipboard when asked"])

        copies.copy("the next copy")
        #expect(copies.texts == ["the next copy", "on the clipboard when asked"])
    }

    @Test func askingIsNotNeededWhenAlreadyAllowed() {
        let copies = Copies()
        let copy = LazyCopy([utf8: Data("made-up".utf8)])
        copy.put(on: copies.pasteboard)
        copies.recorder.askMacOS()
        #expect(copy.requests.isEmpty)
    }

    /// The log has counts, kinds and sizes. Nothing that was copied is in it: no text,
    /// no part of it, no file name.
    @Test func theLogSaysNothingOfWhatWasCopied() throws {
        let copies = Copies()
        copies.recorder.refreshAccess()
        copies.copy("a-made-up-phrase-to-look-for")
        copies.copy("a-made-up-phrase-to-look-for")
        copies.pasteboard.clearContents()
        copies.pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/made-up/Unmistakable-name.txt") as NSURL])
        copies.look()
        LazyCopy([utf8: Data("a-made-up-secret".utf8)]).put(on: copies.pasteboard, alsoOffering: ["org.nspasteboard.ConcealedType"])
        copies.look()
        copies.recorder.remove(try #require(copies.recorder.history.entries.first).id)
        copies.recorder.clear()

        #expect(copies.log == [
            "reading the clipboard: allowed",
            "kept text, 28 bytes; 1 in the history, 28 bytes",
            "text copied again, moved to the top; 1 in the history, 28 bytes",
            "kept files, 41 bytes; 2 in the history, 69 bytes",
            "not kept: marked concealed",
            "one entry removed; 1 in the history, 28 bytes",
            "cleared, 1 removed",
        ])
        for line in copies.log {
            #expect(!line.contains("phrase"))
            #expect(!line.contains("Unmistakable"))
            #expect(!line.contains("secret"))
        }
    }

    @Test func theAccessSettingIsLoggedWhenItChanges() {
        let copies = Copies()
        copies.access = .asks(listed: false)
        copies.recorder.refreshAccess()
        copies.recorder.refreshAccess()
        copies.access = .denied
        copies.recorder.refreshAccess()
        #expect(copies.log == [
            "reading the clipboard: macOS asks first; it has not asked yet",
            "reading the clipboard: not allowed",
        ])
    }

    @Test func sizesReadAsSizes() {
        #expect(ClipboardRecorder.size(512) == "512 bytes")
        #expect(ClipboardRecorder.size(2_048) == "2.0 KB")
        #expect(ClipboardRecorder.size(3 * 1024 * 1024) == "3.0 MB")
    }
}

/// How a paste reaches the app in front. Nothing here presses a menu item or sends a key.
@MainActor
@Suite struct ClipboardPasterTests {
    private final class World {
        var front: (pid: pid_t, bundleID: String?)? = (pid: 4242, bundleID: "com.example.Notes")
        var isTrusted = true
        var menu = AppMenu.Answer.pressed
        var keystrokeWorks = true

        var pastedInCutter = 0
        var menusAsked: [pid_t] = []
        var keystrokes = 0
        var log: [String] = []
        var results: [ClipboardPaster.Route?] = []

        lazy var paster: ClipboardPaster = {
            var environment = ClipboardPaster.Environment()
            environment.frontApp = { [unowned self] in front }
            environment.ownPID = 1
            environment.isTrusted = { [unowned self] in isTrusted }
            environment.pasteInCutter = { [unowned self] in pastedInCutter += 1 }
            environment.pressMenuItem = { [unowned self] pid in
                menusAsked.append(pid)
                return menu
            }
            environment.postKeystroke = { [unowned self] in
                keystrokes += 1
                return keystrokeWorks
            }
            environment.log = { [unowned self] in log.append($0) }
            environment.inBackground = { $0() }
            environment.onMain = { $0() }
            let paster = ClipboardPaster(environment: environment)
            paster.onResult = { [unowned self] in results.append($0) }
            return paster
        }()
    }

    @Test func theAppsOwnPasteMenuItemIsPressedFirst() {
        let world = World()
        world.paster.paste()
        #expect(world.menusAsked == [4242])
        #expect(world.keystrokes == 0)
        #expect(world.results == [.menuItem])
        #expect(world.log == ["pasted into com.example.Notes by its Paste menu item"])
    }

    /// A press the app was slow to confirm is not followed by the keystroke: that could
    /// paste twice.
    @Test func aSlowlyConfirmedPressIsNotFollowedByTheKeystroke() {
        let world = World()
        world.menu = .pressedWithoutAnswer
        world.paster.paste()
        #expect(world.keystrokes == 0)
        #expect(world.results == [.menuItem])
    }

    @Test(arguments: [AppMenu.Answer.notFound, .disabled, .failed(-25204)])
    func withoutAUsableMenuItemCommandVIsSent(answer: AppMenu.Answer) {
        let world = World()
        world.menu = answer
        world.paster.paste()
        #expect(world.menusAsked == [4242])
        #expect(world.keystrokes == 1)
        #expect(world.results == [.keystroke])
        #expect(world.log.last == "sent Command-V to com.example.Notes")
    }

    /// Both ways take Accessibility access. Without it nothing is tried; the entry is
    /// on the clipboard for pasting by hand.
    @Test func withoutAccessibilityAccessNothingIsPasted() {
        let world = World()
        world.isTrusted = false
        world.paster.paste()
        #expect(world.menusAsked.isEmpty)
        #expect(world.keystrokes == 0)
        #expect(world.results == [nil])
        #expect(world.log == ["not pasted into com.example.Notes: no Accessibility access; the entry is on the clipboard"])
    }

    @Test func aKeystrokeThatCannotBeSentIsReported() {
        let world = World()
        world.menu = .notFound
        world.keystrokeWorks = false
        world.paster.paste()
        #expect(world.results == [nil])
    }

    @Test func inCutterItselfThePasteIsCuttersOwn() {
        let world = World()
        world.front = (pid: 1, bundleID: "com.ericzakariasson.Cutter")
        world.paster.paste()
        #expect(world.pastedInCutter == 1)
        #expect(world.menusAsked.isEmpty)
        #expect(world.results == [.cutterItself])
    }

    @Test func withNoAppInFrontNothingIsPasted() {
        let world = World()
        world.front = nil
        world.paster.paste()
        #expect(world.menusAsked.isEmpty)
        #expect(world.keystrokes == 0)
        #expect(world.results == [nil])
    }

    @Test func anAppWithoutAnIdentifierIsNotNamed() {
        let world = World()
        world.front = (pid: 9, bundleID: nil)
        world.paster.paste()
        #expect(world.log == ["pasted into an app without an identifier by its Paste menu item"])
    }

    /// The keystroke is exactly Command-V: built here, not sent.
    @Test func theKeystrokeCarriesCommandAndNothingElse() throws {
        let events = try #require(ClipboardPaster.keystrokeEvents(keyCode: 9))
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        for event in events {
            #expect(event.getIntegerValueField(.keyboardEventKeycode) == 9)
            let held = event.flags.intersection([.maskControl, .maskCommand, .maskAlternate, .maskShift, .maskSecondaryFn, .maskAlphaShift])
            #expect(held == .maskCommand)
        }
    }

    /// The key that types V with Command held is not the same key on every layout.
    @Test func theKeyForVFollowsTheKeyboardLayout() {
        #expect(ClipboardPaster.pasteKeyCode { $0 == 9 ? "v" : "x" } == 9)
        #expect(ClipboardPaster.pasteKeyCode { $0 == 47 ? "V" : "k" } == 47)
        #expect(ClipboardPaster.pasteKeyCode { _ in nil } == 9)
    }

    @Test func theMarkItLooksForIsTheSystemsOwn() {
        #expect(ClipboardPaster.menuItemIdentifier == "paste:")
    }
}

private func keyDown(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
    )!
}

@MainActor
@Suite struct ClipboardPanelModelTests {
    private final class Panel {
        let copies = Copies()
        var steps: [String] = []
        var canPaste = true
        var afterClosing: [() -> Void] = []
        private(set) var model: ClipboardPanelModel!

        init(_ texts: [String] = ["one", "two", "three"]) {
            texts.forEach(copies.copy)
            var environment = ClipboardPanelModel.Environment()
            environment.close = { [unowned self] in steps.append("close") }
            environment.pasteIntoFrontApp = { [unowned self] in
                steps.append("paste, with \"\(copies.pasteboard.string(forType: .string) ?? "nothing")\" on the pasteboard")
            }
            environment.openPrivacySettings = { [unowned self] in steps.append("open settings") }
            environment.canPaste = { [unowned self] in canPaste }
            environment.afterClosing = { [unowned self] in afterClosing.append($0) }
            model = ClipboardPanelModel(recorder: copies.recorder, environment: environment)
            model.prepare()
        }

        var selected: String? {
            model.selectedEntry?.text
        }
    }

    @Test func theNewestEntryIsSelectedWhenThePanelOpens() {
        let panel = Panel()
        #expect(panel.model.content == .list)
        #expect(panel.selected == "three")

        panel.model.perform(.move(.down))
        panel.copies.copy("four")
        panel.model.prepare()
        #expect(panel.selected == "four")
    }

    /// Something copied just before the shortcut is in the list when the panel opens.
    @Test func aCopyMadeAMomentAgoIsThereWhenThePanelOpens() {
        let panel = Panel()
        panel.copies.pasteboard.clearContents()
        panel.copies.pasteboard.setString("copied a moment ago", forType: .string)
        panel.model.prepare()
        #expect(panel.selected == "copied a moment ago")
    }

    @Test func theArrowsMoveThroughTheList() {
        let panel = Panel()
        panel.model.perform(.move(.down))
        #expect(panel.selected == "two")
        panel.model.perform(.move(.down))
        panel.model.perform(.move(.down))
        #expect(panel.selected == "one")
        panel.model.perform(.move(.first))
        #expect(panel.selected == "three")
        panel.model.perform(.move(.up))
        #expect(panel.selected == "three")
        panel.model.perform(.move(.last))
        #expect(panel.selected == "one")
    }

    /// The order matters: the entry is on the clipboard, then the panel lets go of the
    /// keyboard, and only then is the paste sent to the app in front.
    @Test func returnPutsTheEntryOnTheClipboardClosesAndPastes() {
        let panel = Panel()
        panel.model.perform(.move(.last))
        panel.model.perform(.paste)

        #expect(panel.steps == ["close", "paste, with \"one\" on the pasteboard"])
        #expect(panel.copies.texts == ["one", "three", "two"])
        // Cutter's own write is not taken for a new copy.
        panel.copies.look()
        #expect(panel.copies.texts == ["one", "three", "two"])
    }

    @Test func aClickedEntryIsPastedTheSameWay() {
        let panel = Panel()
        panel.model.paste(panel.model.entries[1])
        #expect(panel.steps == ["close", "paste, with \"two\" on the pasteboard"])
    }

    @Test func copyPutsTheEntryOnTheClipboardAndLeavesThePastingToTheUser() {
        let panel = Panel()
        panel.model.perform(.move(.down))
        panel.model.perform(.copy)
        #expect(panel.steps == ["close"])
        #expect(panel.copies.pasteboard.string(forType: .string) == "two")
    }

    /// The entry that takes a removed one's place is selected, so that several can be
    /// removed in a row.
    @Test func removingSelectsTheEntryThatTakesItsPlace() {
        let panel = Panel()
        panel.model.perform(.move(.down))
        panel.model.perform(.remove)
        #expect(panel.copies.texts == ["three", "one"])
        #expect(panel.selected == "one")
        panel.model.perform(.remove)
        #expect(panel.selected == "three")
        panel.model.perform(.remove)
        #expect(panel.model.selectedID == nil)
        #expect(panel.model.content == .empty)
        #expect(panel.steps.isEmpty)
    }

    @Test func clearEmptiesTheHistoryAndLeavesThePanelOpen() {
        let panel = Panel()
        panel.model.perform(.clear)
        #expect(panel.copies.recorder.history.entries.isEmpty)
        #expect(panel.model.content == .empty)
        #expect(panel.steps.isEmpty)
        // With nothing in it, the keys have nothing to act on.
        panel.model.perform(.paste)
        panel.model.perform(.copy)
        panel.model.perform(.remove)
        panel.model.perform(.move(.down))
        #expect(panel.steps.isEmpty)
    }

    @Test func escapeClosesWithoutTouchingTheClipboard() {
        let panel = Panel()
        let before = panel.copies.pasteboard.changeCount
        panel.model.perform(.close)
        #expect(panel.steps == ["close"])
        #expect(panel.copies.pasteboard.changeCount == before)
    }

    /// While macOS would ask, the panel says so. Return makes the one deliberate read,
    /// after the panel has closed, because the question macOS puts up takes the keyboard.
    @Test func whenMacOSWouldAskReturnAsksOnceAfterClosing() {
        let panel = Panel([])
        panel.copies.access = .asks(listed: false)
        let copy = LazyCopy([utf8: Data("made-up".utf8)])
        copy.onRequest = { panel.copies.access = .asks(listed: true) }
        copy.put(on: panel.copies.pasteboard)
        panel.copies.look()
        panel.model.prepare()
        #expect(panel.model.content == .needsToAsk)

        panel.model.perform(.paste)
        #expect(panel.steps == ["close"])
        #expect(copy.requests.isEmpty)
        #expect(panel.afterClosing.count == 1)

        panel.afterClosing.removeFirst()()
        #expect(copy.requests == [utf8])
    }

    @Test(arguments: [ClipboardAccess.asks(listed: true), .denied])
    func whenItTakesASettingReturnOpensThatSetting(access: ClipboardAccess) {
        let panel = Panel([])
        panel.copies.access = access
        panel.model.prepare()
        #expect(panel.model.content == (access == .denied ? .denied : .needsSetting))

        panel.model.perform(.paste)
        #expect(panel.steps == ["close", "open settings"])
    }

    /// What was kept earlier stays usable when reading is switched off later.
    @Test func entriesAlreadyKeptStayWhenReadingIsNoLongerAllowed() {
        let panel = Panel()
        panel.copies.access = .denied
        panel.model.prepare()
        #expect(panel.model.content == .list)
        panel.model.perform(.paste)
        #expect(panel.steps == ["close", "paste, with \"three\" on the pasteboard"])
    }

    @Test func keysMapToWhatThePanelDoes() {
        func command(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> ClipboardPanelModel.Command? {
            ClipboardPanelModel.command(for: keyDown(keyCode, characters, modifiers))
        }
        #expect(command(126) == .move(.up))
        #expect(command(125) == .move(.down))
        #expect(command(115) == .move(.first))
        #expect(command(119) == .move(.last))
        #expect(command(126, "", [.command]) == .move(.first))
        #expect(command(125, "", [.command]) == .move(.last))
        #expect(command(36) == .paste)
        #expect(command(76) == .paste)
        #expect(command(36, "", [.shift]) == .pastePlain)
        #expect(command(76, "", [.shift]) == .pastePlain)
        #expect(command(51) == .remove)
        #expect(command(117) == .remove)
        #expect(command(51, "", [.command]) == .remove)
        #expect(command(51, "", [.command, .shift]) == .clear)
        #expect(command(53) == .escape)
        #expect(command(49, " ") == .togglePreview)
        #expect(command(16, "y", [.command]) == .togglePreview)
        #expect(command(35, "p", [.command]) == .togglePin)
        #expect(command(8, "c", [.command]) == .copy)
        #expect(command(13, "w", [.command]) == .close)
        // Not the panel's: keys with modifiers it has no use for.
        #expect(command(9, "v", [.command]) == nil)
        #expect(command(36, "", [.option]) == nil)
        #expect(command(51, "", [.option]) == nil)
        #expect(command(121) == nil)
        #expect(command(0, "a", [.control]) == nil)
        #expect(command(0, "a", [.command, .option]) == nil)
    }

    @Test func theLabelsCount() {
        #expect(ClipboardHistoryView.countLabel(1) == "1 item")
        #expect(ClipboardHistoryView.countLabel(12) == "12 items")
        #expect(ClipboardHistoryView.notRecordingLabel(notKept: 0) == "Not recording")
        #expect(ClipboardHistoryView.notRecordingLabel(notKept: 3) == "Not recording · 3 copies not kept")
    }
}

/// What a row says: a title in a person's terms, then the kind, the app it came from
/// and its age. The apps named here are made up or ship with macOS.
@MainActor
@Suite struct ClipboardRowTests {
    private let now = Date(timeIntervalSinceReferenceDate: 9_000)

    private func details(apps: [String: String] = ["com.apple.Safari": "Safari", "com.apple.Notes": "Notes"]) -> ClipboardRowDetails {
        let details = ClipboardRowDetails()
        details.home = "/Users/sample"
        details.lookUp = { apps[$0].map { ClipboardRowDetails.App(name: $0, icon: nil) } }
        return details
    }

    private func entry(
        _ kind: ClipboardEntry.Kind, _ type: String, _ data: Data, secondsAgo: TimeInterval, from source: String? = nil
    ) -> ClipboardEntry {
        ClipboardEntry(date: now.addingTimeInterval(-secondsAgo), kind: kind, items: [[.init(type: type, data: data)]], source: source)
    }

    @Test func aLinkShowsItsSiteThenWhatTellsItApartAndWhereItWasCopied() {
        let link = entry(.text, utf8, Data("https://www.example.com/guides/setup".utf8), secondsAgo: 120, from: "com.apple.Safari")
        let text = details().text(for: link, now: now)
        #expect(text.title == "example.com › guides/setup")
        #expect(text.detail == "Link · Safari · 2 minutes ago")
    }

    /// In a list, two links that would read the same say more; shown one at a time they
    /// are short. When one of them leaves the list, the other is short again.
    @Test func linksThatWouldReadTheSameInTheListSayMore() {
        let first = entry(.text, utf8, Data("https://example.com/a/b/c?id=1".utf8), secondsAgo: 1)
        let second = entry(.text, utf8, Data("https://example.com/a/b/c?id=2".utf8), secondsAgo: 2)
        let details = details()
        #expect(details.text(for: first, now: now).title == "example.com › a/b/c")

        details.show([first, second])
        #expect(details.text(for: first, now: now).title == "example.com › a/b/c?id=1")
        #expect(details.text(for: second, now: now).title == "example.com › a/b/c?id=2")

        details.show([second])
        #expect(details.text(for: second, now: now).title == "example.com › a/b/c")
    }

    @Test func textShowsItsFirstMeaningfulLineAndItsLength() {
        let note = entry(.text, utf8, Data("\n  made-up\ttext \nand more".utf8), secondsAgo: 3, from: "com.apple.Notes")
        let text = details().text(for: note, now: now)
        #expect(text.title == "made-up text")
        #expect(text.detail == "Text, 2 lines · Notes · just now")
    }

    @Test func aPictureShowsItsSize() throws {
        let png = try picture(width: 60, height: 40, as: .png)
        let text = details().text(for: entry(.image, "public.png", png, secondsAgo: 5 * 60), now: now)
        #expect(text.title == "Picture")
        #expect(text.detail == "60 × 40 pixels · 5 minutes ago")
    }

    @Test func aFileShowsItsNameAndItsFolderWithTheHomeFolderShortened() {
        let file = entry(.files, "public.file-url", Data("file:///Users/sample/Desktop/One.txt".utf8), secondsAgo: 3 * 3600)
        let text = details().text(for: file, now: now)
        #expect(text.title == "One.txt")
        #expect(text.detail == "File in ~/Desktop · 3 hours ago")
    }

    /// An app that is not on this Mac, or a copy whose app is not known, is left out of
    /// the line; nothing is put in its place.
    @Test func anUnknownSourceIsLeftOut() {
        let unknown = entry(.text, utf8, Data("made-up".utf8), secondsAgo: 45, from: "com.example.not-installed")
        #expect(details().text(for: unknown, now: now).detail == "Text · 45 seconds ago")
        #expect(details().app(for: unknown) == nil)
        let none = entry(.text, utf8, Data("made-up".utf8), secondsAgo: 45)
        #expect(details().text(for: none, now: now).detail == "Text · 45 seconds ago")
    }

    @Test func eachAppIsLookedUpOnce() {
        var lookups = 0
        let details = ClipboardRowDetails()
        details.lookUp = { _ in
            lookups += 1
            return ClipboardRowDetails.App(name: "Safari", icon: nil)
        }
        let first = entry(.text, utf8, Data("one".utf8), secondsAgo: 1, from: "com.apple.Safari")
        let second = entry(.text, utf8, Data("two".utf8), secondsAgo: 2, from: "com.apple.Safari")
        // The apps are found when the history is shown, not when a row is drawn.
        details.show([first, second])
        #expect(lookups == 1)
        _ = details.text(for: first, now: now)
        _ = details.text(for: second, now: now)
        _ = details.row(for: first)
        details.show([second, first])
        #expect(lookups == 1)
    }

    /// The real lookup reads the name and icon of an installed app. Finder is on every Mac.
    @Test func anInstalledAppHasANameAndAnIcon() throws {
        let finder = try #require(ClipboardRowDetails.installedApp("com.apple.finder"))
        #expect(finder.name == "Finder")
        #expect(finder.icon != nil)
        #expect(ClipboardRowDetails.installedApp("com.example.not-installed") == nil)
    }

    @Test func agesReadAsAges() {
        func age(_ seconds: TimeInterval) -> String {
            ClipboardRowDetails.age(of: now.addingTimeInterval(-seconds), now: now)
        }
        #expect(age(2) == "just now")
        #expect(age(59) == "59 seconds ago")
        #expect(age(60) == "1 minute ago")
        #expect(age(150) == "2 minutes ago")
        #expect(age(3_700) == "1 hour ago")
        #expect(age(2 * 86_400) == "2 days ago")
    }
}

/// The panel itself is never put on screen here, and nothing is pasted anywhere.
@MainActor
@Suite struct ClipboardPanelControllerTests {
    private final class Session {
        let copies = Copies()
        var reasons: [KeyboardPanelController.CloseReason] = []
        var delays: [TimeInterval] = []
        var delayed: [() -> Void] = []
        var pastes = 0
        var isOpenWhenPasting: [Bool] = []
        private(set) var controller: ClipboardPanelController!

        init() {
            ["one", "two"].forEach(copies.copy)
            var environment = ClipboardPaster.Environment()
            environment.frontApp = { (pid: 4242, bundleID: "com.example.Notes") }
            environment.ownPID = 1
            environment.isTrusted = { true }
            environment.pasteInCutter = {}
            environment.pressMenuItem = { [unowned self] _ in
                pastes += 1
                isOpenWhenPasting.append(controller.isOpen)
                return .pressed
            }
            environment.postKeystroke = { false }
            environment.log = { _ in }
            environment.inBackground = { $0() }
            environment.onMain = { $0() }
            controller = ClipboardPanelController(recorder: copies.recorder, paster: ClipboardPaster(environment: environment))
            controller.listensToTheSystem = false
            controller.putsThePanelOnScreen = false
            controller.onClose = { [unowned self] in reasons.append($0) }
            controller.after = { [unowned self] delay, work in
                delays.append(delay)
                delayed.append(work)
            }
            controller.model.environment.canPaste = { true }
            controller.model.environment.openPrivacySettings = {}
        }
    }

    @Test func theShortcutOpensThePanelOnTheNewestEntryAndClosesItAgain() {
        let session = Session()
        #expect(!session.controller.isOpen)
        session.controller.toggle()
        #expect(session.controller.isOpen)
        #expect(session.controller.model.selectedEntry?.text == "two")

        session.controller.toggle()
        #expect(!session.controller.isOpen)
        #expect(session.reasons == [.toggledOff])
    }

    /// The paste is sent a moment after the panel has closed, when the app in front
    /// has the keyboard again, and it is sent once.
    @Test func pastingClosesThePanelFirstAndPastesAMomentLater() {
        let session = Session()
        session.controller.toggle()
        #expect(session.controller.handleKey(keyDown(36)))

        #expect(!session.controller.isOpen)
        #expect(session.reasons == [.command])
        #expect(session.pastes == 0)
        #expect(session.delays == [ClipboardPanelController.pasteDelay])
        #expect(session.copies.pasteboard.string(forType: .string) == "two")

        session.delayed.removeFirst()()
        #expect(session.pastes == 1)
        #expect(session.isOpenWhenPasting == [false])
    }

    @Test func escapeClosesAndPastesNothing() {
        let session = Session()
        session.controller.toggle()
        #expect(session.controller.handleKey(keyDown(53)))
        #expect(session.reasons == [.command])
        #expect(session.delayed.isEmpty)
    }

    /// The rules for letting go of the keyboard are the ones the screenshots panel has.
    @Test func thePanelLetsGoOfTheKeyboardLikeTheScreenshotsPanel() {
        for reason in [KeyboardPanelController.CloseReason.lostKeyboard, .clickElsewhere, .otherAppCameForward, .cutterDeactivated, .sleep] {
            let session = Session()
            session.controller.toggle()
            switch reason {
            case .lostKeyboard:
                session.controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
            case .otherAppCameForward:
                session.controller.appCameForward(processIdentifier: 1)
            default:
                session.controller.close(reason)
            }
            #expect(!session.controller.isOpen)
            #expect(session.reasons == [reason])
            #expect(session.delayed.isEmpty)
        }
    }

    @Test func keysThePanelHasNoUseForAreLeftAlone() {
        let session = Session()
        session.controller.toggle()
        #expect(!session.controller.handleKey(keyDown(9, "v", [.command])))
        #expect(!session.controller.handleKey(keyDown(48, "\t")))
        #expect(!session.controller.handleKey(keyDown(122, "\u{F704}")))
        #expect(session.controller.isOpen)
        #expect(session.controller.model.query.isEmpty)
    }

    /// A letter typed in the open panel is the panel's: it narrows the list.
    @Test func typingInThePanelFiltersIt() {
        let session = Session()
        session.controller.toggle()
        #expect(session.controller.handleKey(keyDown(31, "o")))
        #expect(session.controller.model.query == "o")
        #expect(session.controller.model.visible.map(\.text) == ["two", "one"])
        #expect(session.controller.handleKey(keyDown(45, "n")))
        #expect(session.controller.model.visible.map(\.text) == ["one"])
        // Closing lets go of what was typed.
        session.controller.toggle()
        #expect(session.controller.model.query.isEmpty)
        session.controller.toggle()
        #expect(session.controller.model.visible.count == 2)
    }

    /// With no list to narrow, letters are not the panel's.
    @Test func typingIsLeftAloneWhereThereIsNoList() {
        let session = Session()
        session.copies.recorder.clear()
        session.controller.toggle()
        #expect(session.controller.model.content == .empty)
        #expect(!session.controller.handleKey(keyDown(0, "a")))
        #expect(session.controller.model.query.isEmpty)
    }

    /// An entry that leaves the history takes its small picture with it at once.
    @Test func aRemovedOrClearedPictureIsNotKeptAsAThumbnail() throws {
        let session = Session()
        let recorder = session.copies.recorder!
        for width in [40, 50, 60] {
            session.copies.pasteboard.clearContents()
            session.copies.pasteboard.setData(try picture(width: width, height: 30, as: .png), forType: .png)
            session.copies.look()
        }
        let pictures = recorder.history.entries.filter { $0.kind == .image }
        #expect(pictures.count == 3)
        pictures.forEach { _ = session.controller.thumbnails.load($0) }
        #expect(session.controller.thumbnails.count == 3)

        recorder.remove(pictures[0].id)
        #expect(session.controller.thumbnails.count == 2)
        #expect(session.controller.thumbnails.cached(pictures[0]) == nil)

        recorder.togglePin(pictures[1].id)
        recorder.clear()
        // The pinned picture is still in the history and keeps its thumbnail.
        #expect(session.controller.thumbnails.count == 1)
        #expect(session.controller.thumbnails.cached(pictures[1]) != nil)
        #expect(session.controller.model.details.counts.entries == 1)

        recorder.remove(pictures[1].id)
        #expect(session.controller.thumbnails.count == 0)
        #expect(session.controller.model.details.counts.entries == 0)
        #expect(session.controller.model.details.counts.apps == 0)
        #expect(recorder.facts.isEmpty)
    }

    /// Nothing of Cutter's fades, scales or slides: its windows are there at once and
    /// gone at once.
    @Test func neitherPanelNorTheMarkupWindowAnimates() {
        let session = Session()
        #expect(session.controller.makePanel().animationBehavior == .none)
        #expect(ScreenshotPanelController().makePanel().animationBehavior == .none)
        let markup = ScreenshotMarkupController().makeWindow(for: NSImage(size: NSSize(width: 300, height: 200)))
        #expect(markup.animationBehavior == .none)
    }

    @Test func thePanelIsBuiltWithTheSameSurfaceAsTheScreenshotsPanel() throws {
        let session = Session()
        let panel = session.controller.makePanel()
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.canBecomeKey)
        #expect(!panel.isVisible)
        let surface = try #require(panel.contentView as? ScreenshotPanelSurface)
        #expect(surface.frame.width == ClipboardHistoryView.size.width + 2 * ScreenshotPanelSurface.margin)
        #expect(surface.frame.height == ClipboardHistoryView.size.height + 2 * ScreenshotPanelSurface.margin)
    }
}
