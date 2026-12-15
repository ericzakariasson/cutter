import AppKit
import Testing

@testable import Cutter
import CutterCore

/// What the two screen-region actions did, recorded. The screen is never captured: where
/// macOS's screenshot tool would write a picture, the test writes a made-up one, or none.
private final class Stage {
    let root: URL
    /// What the stand-in for the screenshot tool leaves in the file: a picture, or
    /// nothing, as when the selection is cancelled.
    var captured: Data?
    var captures: [URL] = []
    /// Held until the test lets the "selection" end.
    var heldCaptures: [() -> Void] = []
    var holdsCaptures = false
    var privateFolders: [URL] = []
    var removed: [URL] = []
    var recognize: (URL) throws -> String = { _ in "" }
    var copiedText: [String] = []
    /// Whether the captured file was already gone when the text was copied.
    var fileWasGoneWhenCopied: [Bool] = []
    var markedUp: [URL] = []
    var marked: [URL] = []
    var outcomes: [ScreenRegionActions.Outcome] = []
    var log: [String] = []
    var folderFails = false
    /// 2026-12-08 16:58:03 UTC.
    var now = Date(timeIntervalSince1970: 1_796_749_083)

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
    }

    /// A folder of the test's own standing in for where screenshots are saved.
    var screenshots: URL {
        root.appendingPathComponent("Desktop", isDirectory: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    func actions(namePrefix: String? = nil) -> ScreenRegionActions {
        let stage = self
        var environment = ScreenRegionActions.Environment()
        let makeFolder = environment.makePrivateFolder
        environment.makePrivateFolder = {
            if stage.folderFails {
                throw CocoaError(.fileWriteNoPermission)
            }
            // The real making of the folder, so that what it makes is checked too.
            let folder = try makeFolder()
            stage.privateFolders.append(folder)
            return folder
        }
        environment.capture = { file, completion in
            stage.captures.append(file)
            let finish = {
                if let captured = stage.captured {
                    try? captured.write(to: file)
                }
                completion(ScreenRegionCapture.holdsSomething(file))
            }
            if stage.holdsCaptures {
                stage.heldCaptures.append(finish)
            } else {
                finish()
            }
        }
        environment.recognizeText = { try stage.recognize($0) }
        environment.copyText = { text in
            stage.copiedText.append(text)
            stage.fileWasGoneWhenCopied.append(stage.captures.last.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false)
        }
        let remove = environment.remove
        environment.remove = { folder in
            stage.removed.append(folder)
            remove(folder)
        }
        environment.inBackground = { $0() }
        environment.onMain = { $0() }
        environment.location = { (stage.screenshots, namePrefix) }
        environment.now = { stage.now }
        environment.markAsScreenCapture = { file in
            stage.marked.append(file)
            try? ScreenshotFinder.markAsScreenCapture(file)
        }
        environment.markUp = { stage.markedUp.append($0) }
        environment.finished = { stage.outcomes.append($0) }
        environment.log = { stage.log.append($0) }
        return ScreenRegionActions(environment: environment)
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

@Suite struct ScreenRegionCaptureTests {
    /// macOS's own tool, asked for a selection without the shutter sound, into one file.
    @Test func theSystemsScreenshotToolIsAskedForASelectionIntoTheFile() {
        let file = URL(fileURLWithPath: "/made-up/folder/region.png")
        #expect(ScreenRegionCapture.arguments(for: file) == ["-i", "-x", "/made-up/folder/region.png"])
        #expect(ScreenRegionCapture.tool.path == "/usr/sbin/screencapture")
        #expect(FileManager.default.isExecutableFile(atPath: ScreenRegionCapture.tool.path))
    }

    /// A cancelled selection leaves no file, or an empty one: neither is a picture.
    @Test func onlyAFileWithSomethingInItCountsAsCaptured() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("region.png")
        #expect(!ScreenRegionCapture.holdsSomething(file))
        try Data().write(to: file)
        #expect(!ScreenRegionCapture.holdsSomething(file))
        try Data([1, 2, 3]).write(to: file)
        #expect(ScreenRegionCapture.holdsSomething(file))
    }
}

/// Text is copied to a pasteboard of the test's own, never to the clipboard.
@MainActor
@Suite struct ScreenRegionTextTests {
    /// End to end, with everything real but the capture itself: a made-up picture of
    /// text stands in for the selection, macOS reads it, and the text is copied.
    @Test func theTextInTheSelectionIsReadAndCopiedAndTheCaptureIsGone() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = try MadeUpTextPicture.png(showing: MadeUpTextPicture.lines)
        stage.recognize = { try TextRecognizer.text(in: $0) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let actions = stage.actions()
        let record = actions.environment.copyText
        actions.environment.copyText = { text in
            record(text)
            ScreenshotClipboard.copy(text: text, to: pasteboard)
        }

        actions.copyTextFromScreenRegion()

        #expect(pasteboard.string(forType: .string) == MadeUpTextPicture.lines.joined(separator: "\n"))
        #expect(stage.outcomes == [.copiedText(lines: 3)])
        #expect(!actions.isCapturing)
        // The picture was removed before the text went anywhere, and nothing is left.
        #expect(stage.fileWasGoneWhenCopied == [true])
        let folder = try #require(stage.privateFolders.first)
        #expect(stage.removed == [folder])
        #expect(!stage.exists(folder))
    }

    /// The capture goes into a new folder of its own that only this user can open, in
    /// the temporary folder, and never into the screenshot folder.
    @Test func theSelectionIsCapturedIntoAPrivateFolderOfItsOwn() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.holdsCaptures = true
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()

        #expect(actions.isCapturing)
        let file = try #require(stage.captures.first)
        let folder = file.deletingLastPathComponent()
        #expect(file.lastPathComponent == "region.png")
        #expect(folder.lastPathComponent.hasPrefix("Cutter-"))
        #expect(folder.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.temporaryDirectory.standardizedFileURL.path)
        let permissions = try #require(FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.screenshots.path).isEmpty)

        // The selection is cancelled: the folder goes.
        stage.heldCaptures.removeFirst()()
        #expect(!stage.exists(folder))
        #expect(!actions.isCapturing)
    }

    @Test func aCancelledSelectionCopiesNothingAndLeavesNothingBehind() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = nil
        var read = 0
        stage.recognize = { _ in
            read += 1
            return "never"
        }
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()

        #expect(stage.outcomes == [.cancelled])
        #expect(read == 0)
        #expect(stage.copiedText.isEmpty)
        let folder = try #require(stage.privateFolders.first)
        #expect(stage.removed == [folder])
        #expect(!stage.exists(folder))
        #expect(!actions.isCapturing)
    }

    @Test func aSelectionWithoutTextCopiesNothingAndLeavesNothingBehind() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = try MadeUpTextPicture.png(showing: [])
        stage.recognize = { try TextRecognizer.text(in: $0) }
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()

        #expect(stage.outcomes == [.noText])
        #expect(stage.copiedText.isEmpty)
        #expect(!stage.exists(try #require(stage.privateFolders.first)))
    }

    @Test func whenReadingFailsTheCaptureIsRemovedAllTheSame() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = Data("not a picture".utf8)
        stage.recognize = { try TextRecognizer.text(in: $0) }
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()

        #expect(stage.outcomes == [.failed])
        #expect(stage.copiedText.isEmpty)
        #expect(!stage.exists(try #require(stage.privateFolders.first)))
        #expect(!actions.isCapturing)
    }

    @Test func withoutAFolderToCaptureIntoNothingIsCaptured() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.folderFails = true
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()

        #expect(stage.captures.isEmpty)
        #expect(stage.outcomes == [.failed])
        #expect(!actions.isCapturing)
    }

    /// While the crosshair is up, asking again starts nothing: one selection at a time,
    /// whichever of the two actions asks.
    @Test func aSecondSelectionIsNotBegunWhileOneIsOnScreen() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.holdsCaptures = true
        stage.captured = try MadeUpTextPicture.png(showing: ["Made-up"])
        stage.recognize = { _ in "Made-up" }
        let actions = stage.actions()

        actions.copyTextFromScreenRegion()
        actions.copyTextFromScreenRegion()
        actions.captureAndMarkUp()

        #expect(stage.captures.count == 1)
        #expect(stage.outcomes == [.busy, .busy])

        stage.heldCaptures.removeFirst()()
        #expect(stage.outcomes == [.busy, .busy, .copiedText(lines: 1)])
        // And then the next one begins as usual.
        stage.holdsCaptures = false
        actions.copyTextFromScreenRegion()
        #expect(stage.captures.count == 2)
        #expect(stage.copiedText == ["Made-up", "Made-up"])
    }

    /// The log gets outcomes, counts and times: no path, no name and nothing that was read.
    @Test func theLogHasOutcomesAndCountsOnly() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        let actions = stage.actions()
        stage.captured = try MadeUpTextPicture.png(showing: ["Made-up"])
        stage.recognize = { _ in "Made-up private line\nAnother one" }
        actions.copyTextFromScreenRegion()
        stage.recognize = { _ in "" }
        actions.copyTextFromScreenRegion()
        stage.recognize = { file in throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file.path]) }
        actions.copyTextFromScreenRegion()
        stage.captured = nil
        actions.copyTextFromScreenRegion()
        actions.captureAndMarkUp()
        stage.captured = try MadeUpTextPicture.png(showing: ["Made-up"])
        actions.captureAndMarkUp()

        #expect(stage.log == [
            "text: copied 2 line(s), read in 0 ms",
            "text: none found, read in 0 ms",
            "text: could not be read (NSCocoaErrorDomain 259)",
            "text: nothing selected",
            "capture: nothing selected",
            "capture: 1 screenshot saved; opening Markup",
        ])
        for line in stage.log {
            let line = line.lowercased()
            #expect(!line.contains("/"))
            #expect(!line.contains("made-up"))
            #expect(!line.contains("another"))
            #expect(!line.contains("screenshot 2"))
            #expect(!line.contains("region"))
            #expect(!line.contains(".png"))
        }
    }
}

@MainActor
@Suite struct CaptureAndMarkUpTests {
    @Test func theSelectionIsSavedAsAScreenshotAndOpensInMarkup() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = try MadeUpTextPicture.png(showing: ["Made-up"])
        let actions = stage.actions()

        actions.captureAndMarkUp()

        let file = try #require(stage.markedUp.first)
        #expect(stage.markedUp.count == 1)
        #expect(stage.captures == [file])
        #expect(file.deletingLastPathComponent().path == stage.screenshots.path)
        #expect(file.lastPathComponent.hasPrefix("Screenshot 2026-12-0"))
        #expect(file.pathExtension == "png")
        #expect(try Data(contentsOf: file) == stage.captured)
        #expect(stage.outcomes == [.captured])
        #expect(!actions.isCapturing)
        // Saved for good, where screenshots go, marked as macOS marks its own, and so
        // listed by the panel. No private folder is involved and nothing is removed.
        #expect(stage.marked == [file])
        #expect(ScreenshotFinder.isMarkedAsScreenCapture(file))
        #expect(try ScreenshotFinder.recent(in: stage.screenshots, namePrefix: nil, limit: 5).map(\.url.lastPathComponent) == [file.lastPathComponent])
        #expect(stage.privateFolders.isEmpty)
        #expect(stage.removed.isEmpty)
        // No text is read and nothing is copied.
        #expect(stage.copiedText.isEmpty)
    }

    @Test func theNameSetForScreenshotsIsUsedAndNoFileIsWrittenOver() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = try MadeUpTextPicture.png(showing: ["Made-up"])
        let actions = stage.actions(namePrefix: "Capture")

        actions.captureAndMarkUp()
        actions.captureAndMarkUp()

        let names = stage.markedUp.map(\.lastPathComponent)
        #expect(names.count == 2)
        #expect(names[0].hasPrefix("Capture 2026-12-0"))
        #expect(names[1] == names[0].replacingOccurrences(of: ".png", with: " 2.png"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.screenshots.path).sorted() == names.sorted())
    }

    @Test func aCancelledSelectionSavesNothingAndOpensNothing() throws {
        let stage = try Stage()
        defer { stage.cleanUp() }
        stage.captured = nil
        let actions = stage.actions()

        actions.captureAndMarkUp()

        #expect(stage.markedUp.isEmpty)
        #expect(stage.marked.isEmpty)
        #expect(stage.outcomes == [.cancelled])
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.screenshots.path).isEmpty)
        #expect(!actions.isCapturing)
    }
}

// MARK: - The two actions in the app: shortcuts, menu, settings

private final class NoHotKeys: HotKeyRegistering {
    var onHotKey: ((WindowAction) -> Void)?
    private(set) var registered: [WindowAction: KeyCombo] = [:]

    func register(_ assignments: [(action: WindowAction, combo: KeyCombo)]) -> [WindowAction: OSStatus] {
        registered = Dictionary(uniqueKeysWithValues: assignments.map { ($0.action, $0.combo) })
        return [:]
    }

    func unregisterAll() {
        registered = [:]
    }
}

@MainActor
@Suite struct ScreenRegionActionsInTheAppTests {
    private let controlOptionReturn = KeyCombo(keyCode: KeyCode.returnKey, modifiers: [.control, .option])
    private let controlOptionSpace = KeyCombo(keyCode: KeyCode.space, modifiers: [.control, .option])

    private func makeModel(
        hotKeys: NoHotKeys = NoHotKeys(),
        act: @escaping (WindowAction) throws -> Void = { _ in },
        isTrusted: @escaping () -> Bool = { true }
    ) -> AppModel {
        AppModel(
            store: ShortcutStore(storage: InMemoryShortcutStorage()),
            permission: AccessibilityPermission(check: isTrusted),
            hotKeys: hotKeys,
            act: act
        )
    }

    @Test func theyGoToTheirOwnDoingsAndMoveNoWindow() {
        var performed: [WindowAction] = []
        var texts = 0
        var captures = 0
        var others = 0
        let model = makeModel(act: { performed.append($0) })
        model.copyTextFromScreenRegion = { texts += 1 }
        model.captureAndMarkUp = { captures += 1 }
        model.toggleRecentScreenshots = { others += 1 }
        model.toggleClipboardHistory = { others += 1 }
        model.showEmojiAndSymbols = { others += 1 }

        model.perform(.ocrScreenRegion)
        #expect(texts == 1)
        #expect(captures == 0)
        model.perform(.captureAndMarkUp)
        #expect(texts == 1)
        #expect(captures == 1)
        #expect(others == 0)
        #expect(performed.isEmpty)
    }

    /// No key is taken until the user gives one. The eight shortcuts there were are
    /// the eight that are registered.
    @Test func noShortcutIsRegisteredForThemByDefault() {
        let hotKeys = NoHotKeys()
        let model = makeModel(hotKeys: hotKeys)
        #expect(hotKeys.registered[.ocrScreenRegion] == nil)
        #expect(hotKeys.registered[.captureAndMarkUp] == nil)
        #expect(hotKeys.registered.count == 8)
        #expect(model.configuration.isDefault)
    }

    /// A shortcut chosen in Settings is live, also without Accessibility access, which
    /// neither action needs.
    @Test func aChosenShortcutRunsThemAlsoWithoutAccessibilityAccess() {
        let hotKeys = NoHotKeys()
        var texts = 0
        var captures = 0
        let model = makeModel(hotKeys: hotKeys, isTrusted: { false })
        model.copyTextFromScreenRegion = { texts += 1 }
        model.captureAndMarkUp = { captures += 1 }

        model.setShortcut(controlOptionReturn, for: .ocrScreenRegion)
        model.setShortcut(controlOptionSpace, for: .captureAndMarkUp)

        #expect(hotKeys.registered[.ocrScreenRegion] == controlOptionReturn)
        #expect(hotKeys.registered[.captureAndMarkUp] == controlOptionSpace)
        hotKeys.onHotKey?(.ocrScreenRegion)
        hotKeys.onHotKey?(.captureAndMarkUp)
        #expect(texts == 1)
        #expect(captures == 1)

        model.resetToDefaults()
        #expect(hotKeys.registered[.ocrScreenRegion] == nil)
        #expect(hotKeys.registered[.captureAndMarkUp] == nil)
    }

    @Test func theMenuListsThemInAGroupOfTheirOwn() throws {
        let menu = NSMenu()
        StatusMenuController(model: makeModel(isTrusted: { false }), screenCount: { 2 }) {}.menuNeedsUpdate(menu)

        let text = try #require(menu.item(withTitle: "Copy Text from Screen Region"))
        let capture = try #require(menu.item(withTitle: "Capture and Mark Up"))
        // Available without Accessibility access, and with no key until one is chosen.
        #expect(text.isEnabled)
        #expect(capture.isEnabled)
        #expect(text.keyEquivalent == "")
        #expect(capture.keyEquivalent == "")
        #expect(text.image != nil)
        #expect(capture.image != nil)
        let index = menu.index(of: text)
        #expect(menu.items[index - 1].isSeparatorItem)
        #expect(menu.items[index - 2].title == "Show Clipboard History")
        #expect(menu.items[index + 1] === capture)
        #expect(menu.items[index + 2].isSeparatorItem)
    }

    @Test func theMenuShowsAChosenShortcut() throws {
        let model = makeModel()
        model.setShortcut(controlOptionReturn, for: .ocrScreenRegion)
        let menu = NSMenu()
        StatusMenuController(model: model, screenCount: { 2 }) {}.menuNeedsUpdate(menu)

        let text = try #require(menu.item(withTitle: "Copy Text from Screen Region"))
        #expect(text.keyEquivalent == "\r")
        #expect(text.keyEquivalentModifierMask == [.control, .option])
    }

    /// The menu and Settings show every action with a symbol; each one names a symbol
    /// that this macOS has.
    @Test func everyActionHasASymbolThatExists() {
        for action in WindowAction.allCases {
            #expect(NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil) != nil, "\(action.rawValue)")
        }
    }
}

// MARK: - Markup: done and copy, and errors in words

@MainActor
@Suite struct MarkupDoneAndCopyTests {
    private let picture = NSImage(size: NSSize(width: 300, height: 200))

    /// What the controller did, and the test's stand-ins for the ⇧ key and the editor.
    private final class Seen {
        var copied: [URL] = []
        var saved: [URL] = []
        var ended: [URL] = []
        var shift = false
        var editorIsUp = false
        let editorWindow = NSWindow()
        /// The controller's clock, which stands still: no test waits for real time.
        var time = Date(timeIntervalSinceReferenceDate: 1_000)
    }

    private func nextTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// A controller that copies to nowhere but the test's list. No editor is opened.
    private func controller(_ seen: Seen) -> ScreenshotMarkupController {
        let controller = ScreenshotMarkupController()
        controller.copy = { seen.copied.append($0) }
        controller.onSaved = { seen.saved.append($0) }
        controller.onClosed = { seen.ended.append($0) }
        controller.isShiftHeld = { seen.shift }
        controller.editorWindows = { seen.editorIsUp ? [seen.editorWindow] : [] }
        controller.now = { seen.time }
        return controller
    }

    private func bitmap(width: Int, height: Int) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    /// A made-up screenshot in a temporary folder.
    private func sample() throws -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Sample.png")
        try bitmap(width: 40, height: 30).write(to: file)
        return (folder, file)
    }

    private func views<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else {
            return []
        }
        if let found = view as? T {
            return [found]
        }
        return view.subviews.flatMap { views(of: type, in: $0) }
    }

    private func noticeLabel(in window: NSWindow) -> NSTextField? {
        views(of: NSTextField.self, in: window.contentView).first { $0.accessibilityIdentifier() == "markup-notice" }
    }

    // MARK: Done with ⇧ held

    @Test func doneWithCopyingSavesCopiesAndDoesNotGoBack() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        let edited = EditedPicture(data: try bitmap(width: 20, height: 10), typeIdentifier: "public.png")

        controller.save(edited, to: file, copying: true)

        // Saved first, then copied: what is copied is the edited picture.
        #expect(try Data(contentsOf: file) == edited.data)
        #expect(seen.saved == [file])
        #expect(seen.copied == [file])
        #expect(controller.notice == nil)
        await nextTurn()
        // The window is gone and the panel is not asked back: a paste is what follows.
        #expect(window.isRetired)
        #expect(seen.ended.isEmpty)
    }

    @Test func plainDoneSavesAndGoesBackAsBeforeWithoutCopying() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        let edited = EditedPicture(data: try bitmap(width: 20, height: 10), typeIdentifier: "public.png")

        controller.save(edited, to: file)

        #expect(try Data(contentsOf: file) == edited.data)
        #expect(seen.copied.isEmpty)
        await nextTurn()
        #expect(window.isRetired)
        #expect(seen.ended == [file])
    }

    /// Copied on Done, the window still waits for the editor to leave the screen, and
    /// then closes without leading back.
    @Test func afterCopyingTheWindowStillWaitsForTheEditorToGo() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        seen.editorIsUp = true
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)

        controller.save(EditedPicture(data: try bitmap(width: 20, height: 10), typeIdentifier: "public.png"), to: file, copying: true)
        await nextTurn()
        #expect(seen.copied == [file])
        #expect(!window.isRetired)

        seen.editorIsUp = false
        controller.checkWhetherTheEditorHasGone()
        await nextTurn()
        #expect(window.isRetired)
        #expect(seen.ended.isEmpty)
    }

    /// What the editor reports when its Done is chosen, with ⇧ held and without: the
    /// key is read at that moment.
    @Test(arguments: [true, false])
    func shiftAtTheEditorsDoneDecidesWhetherThePictureIsCopied(_ shift: Bool) async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let returned = folder.appendingPathComponent("Returned.png")
        try bitmap(width: 24, height: 12).write(to: returned)
        let seen = Seen()
        seen.shift = shift
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        // The service is only named here, as who is calling. It is not performed: no
        // editor opens.
        let service = try #require(NSSharingService(named: ScreenshotMarkupController.serviceName))

        controller.sharingService(service, didShareItems: [returned])
        // ⇧ let go right after the click: what counts is how it was at Done.
        seen.shift = false
        for _ in 0..<20 where seen.saved.isEmpty {
            await nextTurn()
        }

        #expect(seen.saved == [file])
        #expect(ScreenshotFile.pixelSize(of: file)?.width == 24)
        #expect(seen.copied == (shift ? [file] : []))
        await nextTurn()
        #expect(window.isRetired)
        #expect(seen.ended == (shift ? [] : [file]))
    }

    // MARK: The window's own Done & Copy

    @Test func theWindowHasADoneAndCopyButtonOnCommandReturn() throws {
        let controller = ScreenshotMarkupController()
        let window = controller.makeWindow(for: picture)
        let buttons = views(of: NSButton.self, in: window.contentView)

        #expect(buttons.map(\.title) == ["Markup", "Open in Preview", "Done & Copy", "Close"])
        let doneAndCopy = try #require(buttons.first { $0.title == "Done & Copy" })
        #expect(doneAndCopy.keyEquivalent == "\r")
        #expect(doneAndCopy.keyEquivalentModifierMask == [.command])
        // The others keep having no key: Return and Escape are the editor's.
        #expect(buttons.filter { $0.title != "Done & Copy" }.allSatisfy { $0.keyEquivalent.isEmpty })
        // The title bar says what the editor's own Done button cannot.
        #expect(window.title == "Markup")
        #expect(window.subtitle.contains("⇧"))
        #expect(window.subtitle.contains("Done"))
    }

    @Test func doneAndCopyCopiesThePictureAsSavedAndClosesWithoutGoingBack() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        let before = try Data(contentsOf: file)

        #expect(controller.finishByCopying())

        #expect(seen.copied == [file])
        #expect(try Data(contentsOf: file) == before)
        #expect(seen.saved.isEmpty)
        await nextTurn()
        #expect(window.isRetired)
        #expect(seen.ended.isEmpty)
        // With the window gone there is nothing more to copy.
        #expect(!controller.finishByCopying())
        #expect(seen.copied == [file])
    }

    /// While the editor is up it may hold changes the file does not have. Copying then
    /// would copy the picture without them, so nothing is copied and the window says
    /// what to do.
    @Test func whileTheEditorIsUpDoneAndCopyCopiesNothingAndSaysHow() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        seen.editorIsUp = true
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)

        #expect(!controller.finishByCopying())

        #expect(seen.copied.isEmpty)
        #expect(!window.isRetired)
        let notice = try #require(controller.notice)
        #expect(notice.contains("Done"))
        #expect(notice.contains("⇧"))
        #expect(noticeLabel(in: window)?.stringValue == notice)
        await nextTurn()
        #expect(seen.ended.isEmpty)
    }

    // MARK: Errors in words

    @Test func whenAllIsWellTheWindowSaysNothing() throws {
        let controller = ScreenshotMarkupController()
        let window = controller.makeWindow(for: picture)
        #expect(controller.notice == nil)
        let label = try #require(noticeLabel(in: window))
        #expect(label.isHidden)
    }

    /// The editor returned something that is not a picture. The file is as it was, the
    /// window stays with its buttons, and it says so where it can be read.
    @Test func anEditThatCannotBeSavedIsSaidInTheWindow() async throws {
        let (folder, file) = try sample()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = Seen()
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        let before = try Data(contentsOf: file)

        controller.save(EditedPicture(data: Data("garbage".utf8), typeIdentifier: "public.image"), to: file, copying: true)

        let notice = try #require(controller.notice)
        #expect(notice.hasPrefix("The changes could not be saved, and the file is unchanged."))
        #expect(notice.contains("not a picture"))
        let label = try #require(noticeLabel(in: window))
        #expect(!label.isHidden)
        #expect(label.stringValue == notice)
        // Nothing was written, nothing copied, and nothing closed.
        #expect(try Data(contentsOf: file) == before)
        #expect(seen.saved.isEmpty)
        #expect(seen.copied.isEmpty)
        await nextTurn()
        #expect(!window.isRetired)
        #expect(seen.ended.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Sample.png"])
    }

    /// The folder has gone meanwhile: the system's own words about it are shown.
    @Test func aFileThatCannotBeWrittenIsSaidInTheWindow() async throws {
        let (folder, file) = try sample()
        let seen = Seen()
        let controller = controller(seen)
        let window = controller.begin(with: file, showing: picture)
        try FileManager.default.removeItem(at: folder)

        controller.save(EditedPicture(data: try bitmap(width: 20, height: 10), typeIdentifier: "public.png"), to: file, copying: true)

        let lead = "The changes could not be saved, and the file is unchanged. "
        let notice = try #require(controller.notice)
        #expect(notice.hasPrefix(lead))
        #expect(notice.count > lead.count)
        #expect(noticeLabel(in: window)?.isHidden == false)
        #expect(seen.copied.isEmpty)
        #expect(seen.saved.isEmpty)
        await nextTurn()
        #expect(!window.isRetired)
    }

    @Test func nothingComingBackFromTheEditorIsSaidInTheWindow() throws {
        let seen = Seen()
        let controller = controller(seen)
        let file = URL(fileURLWithPath: "/samples/Sample 1.png")
        let window = controller.begin(with: file, showing: picture)

        controller.save(nil, to: file, copying: true)

        #expect(controller.notice == "Markup returned nothing that could be saved. The file is unchanged.")
        #expect(noticeLabel(in: window)?.stringValue == controller.notice)
        #expect(seen.copied.isEmpty)
        #expect(!window.isRetired)
    }

    @Test func anEditorThatFailsToOpenIsSaidInTheWindowAndACancelIsNot() async throws {
        let seen = Seen()
        let controller = controller(seen)
        let file = URL(fileURLWithPath: "/samples/Sample 1.png")
        let window = controller.begin(with: file, showing: picture)
        let service = try #require(NSSharingService(named: ScreenshotMarkupController.serviceName))

        controller.sharingService(service, didFailToShareItems: [], error: NSError(domain: "MadeUpDomain", code: 7))
        #expect(controller.notice == "Markup did not open. Try Markup again, or open the picture in Preview.")
        #expect(noticeLabel(in: window)?.isHidden == false)
        #expect(!window.isRetired)

        // A new edit starts with nothing to say.
        let next = controller.begin(with: file, showing: picture)
        #expect(controller.notice == nil)
        #expect(noticeLabel(in: next)?.isHidden == true)

        controller.sharingService(service, didFailToShareItems: [], error: CocoaError(.userCancelled))
        #expect(controller.notice == nil)
        await nextTurn()
        #expect(next.isRetired)
        #expect(seen.ended == [file])
    }
}
