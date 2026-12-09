import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

// MARK: - The panel: Copy Text, Move to Trash, the full-size view

/// What the model did to the world, recorded instead of done. Nothing here reads a
/// picture, touches the clipboard or moves a file, unless a test says how.
private final class World {
    var listed: [Screenshot]
    var folderReads = 0
    var readText: [String] = []
    var copiedText: [String] = []
    var trashed: [String] = []
    var opened: [String] = []
    var copied: [String] = []
    var closes = 0
    var log: [String] = []
    /// What was put off until later: status lines going away.
    var later: [(delay: TimeInterval, work: () -> Void)] = []
    /// Work handed to the background, held until the test lets it run.
    var pending: [() -> Void] = []
    var recognize: (URL) throws -> String = { _ in "" }
    var trash: (URL) throws -> Void = { _ in }

    init(_ listed: [Screenshot]) {
        self.listed = listed
    }

    func runPending() {
        let work = pending
        pending = []
        work.forEach { $0() }
    }

    func runLater() {
        let work = later
        later = []
        work.forEach { $0.work() }
    }
}

private func samples(_ count: Int, recordingAt recording: Int? = nil) -> [Screenshot] {
    (0..<count).map { index in
        Screenshot(
            url: URL(fileURLWithPath: "/samples/Sample \(index).\(index == recording ? "mov" : "png")"),
            date: Date(timeIntervalSinceReferenceDate: TimeInterval(1_000 - index))
        )
    }
}

private func makeModel(_ world: World, deferred: Bool = false) -> ScreenshotBrowserModel {
    var environment = ScreenshotBrowserModel.Environment()
    environment.location = { (URL(fileURLWithPath: "/samples", isDirectory: true), nil) }
    environment.find = { _, _ in
        world.folderReads += 1
        return world.listed
    }
    environment.inBackground = { work in
        if deferred {
            world.pending.append(work)
        } else {
            work()
        }
    }
    environment.onMain = { $0() }
    environment.edit = { _ in }
    environment.open = { world.opened.append($0.lastPathComponent) }
    environment.copy = { world.copied.append($0.lastPathComponent) }
    environment.reveal = { _ in }
    environment.close = { world.closes += 1 }
    environment.recognizeText = { file in
        world.readText.append(file.lastPathComponent)
        return try world.recognize(file)
    }
    environment.copyText = { world.copiedText.append($0) }
    environment.trash = { file in
        try world.trash(file)
        world.trashed.append(file.lastPathComponent)
        world.listed.removeAll { $0.url == file }
    }
    environment.after = { delay, work in world.later.append((delay, work)) }
    environment.now = { Date(timeIntervalSinceReferenceDate: 5_000) }
    environment.log = { world.log.append($0) }
    let model = ScreenshotBrowserModel(environment: environment)
    model.reload()
    if deferred {
        world.runPending()
    }
    return model
}

private func keyDown(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
    )!
}

private func command(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> ScreenshotBrowserModel.Command? {
    ScreenshotBrowserModel.command(for: keyDown(keyCode, characters, modifiers))
}

@Suite struct ScreenshotPolishKeyTests {
    @Test func commandTCopiesTheText() {
        #expect(command(17, "t", [.command]) == .copyText)
        #expect(command(17, "T", [.command, .capsLock]) == .copyText)
        #expect(command(17, "t") == nil)
        #expect(command(17, "t", [.command, .shift]) == nil)
    }

    @Test func commandDeleteMovesToTheTrash() {
        #expect(command(KeyCode.delete, "\u{7F}", [.command]) == .trash)
        // Delete by itself does nothing: a file does not go on a slip of the finger.
        #expect(command(KeyCode.delete, "\u{7F}") == nil)
        #expect(command(KeyCode.delete, "\u{7F}", [.command, .option]) == nil)
        #expect(command(KeyCode.forwardDelete, "\u{F728}", [.command]) == nil)
    }

    @Test func spaceShowsTheFullSizeView() {
        #expect(command(KeyCode.space, " ") == .togglePreview)
        #expect(command(KeyCode.space, " ", [.command]) == nil)
        #expect(command(KeyCode.space, " ", [.control, .command]) == nil)
    }
}

@Suite struct ScreenshotCopyTextTests {
    @Test func theTextOfTheSelectedScreenshotIsCopiedAndThePanelStays() {
        let world = World(samples(3))
        world.recognize = { _ in "First made-up line\nSecond made-up line" }
        let model = makeModel(world)
        model.selection = 1

        model.perform(.copyText)

        #expect(world.readText == ["Sample 1.png"])
        #expect(world.copiedText == ["First made-up line\nSecond made-up line"])
        #expect(model.status == "Copied text")
        #expect(!model.isReadingText)
        // The footer says how it went, so the panel is still there to say it.
        #expect(world.closes == 0)
        #expect(model.selection == 1)
    }

    @Test func aPictureWithoutTextSaysSoAndCopiesNothing() {
        let world = World(samples(2))
        let model = makeModel(world)

        model.perform(.copyText)

        #expect(world.readText == ["Sample 0.png"])
        #expect(world.copiedText.isEmpty)
        #expect(model.status == "No text found")
        #expect(world.closes == 0)
    }

    /// A recording has no text to read: nothing is tried, and the footer says why.
    @Test func aRecordingIsNotRead() {
        let world = World(samples(3, recordingAt: 0))
        let model = makeModel(world)

        model.perform(.copyText)

        #expect(world.readText.isEmpty)
        #expect(world.copiedText.isEmpty)
        #expect(model.status == "No text in a recording")
        #expect(!model.isReadingText)
        #expect(world.closes == 0)
    }

    @Test func aPictureThatCannotBeReadSaysSoAndCopiesNothing() {
        let world = World(samples(2))
        world.recognize = { _ in throw TextRecognizer.Failure.notAPicture }
        let model = makeModel(world)

        model.perform(.copyText)

        #expect(world.copiedText.isEmpty)
        #expect(model.status == "Could not read the text")
        #expect(!model.isReadingText)
    }

    /// Reading happens in the background. Until it is done the footer says so, and a
    /// second ⌘T does not start a second reading.
    @Test func whileTheTextIsReadTheFooterSaysSoAndNothingStartsTwice() {
        let world = World(samples(2))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world, deferred: true)

        model.perform(.copyText)
        #expect(model.status == "Reading text…")
        #expect(model.isReadingText)
        #expect(world.readText.isEmpty)
        // That line stays until the reading ends: nothing is set to take it down.
        #expect(world.later.isEmpty)

        model.perform(.copyText)
        #expect(world.pending.count == 1)

        world.runPending()
        #expect(world.readText == ["Sample 0.png"])
        #expect(world.copiedText == ["Made-up text"])
        #expect(model.status == "Copied text")
        #expect(!model.isReadingText)
    }

    @Test func theWordInTheFooterGoesAwayByItself() {
        let world = World(samples(2))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world)

        model.perform(.copyText)
        #expect(model.status == "Copied text")
        #expect(world.later.map(\.delay) == [ScreenshotBrowserModel.statusDuration])

        world.runLater()
        #expect(model.status == nil)
    }

    /// The timer of an earlier word does not take a later one down early.
    @Test func anEarlierTimerLeavesALaterWordUp() {
        let world = World(samples(2))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world)

        model.perform(.copyText)
        let first = world.later
        world.later = []
        world.recognize = { _ in "" }
        model.perform(.copyText)
        #expect(model.status == "No text found")

        first.forEach { $0.work() }
        #expect(model.status == "No text found")
        world.runLater()
        #expect(model.status == nil)
    }

    @Test func aNewOpeningOfThePanelStartsWithoutAnOldWord() {
        let world = World(samples(2))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world)
        model.perform(.copyText)
        model.perform(.togglePreview)

        model.beginSession()
        #expect(model.status == nil)
        #expect(!model.isPreviewing)
        // And the old word's timer does nothing to what comes after.
        world.runLater()
        #expect(model.status == nil)
    }

    /// The log gets how many lines and how long, and nothing that was read or named.
    @Test func theLogHasCountsAndTimesOnly() {
        let world = World(samples(3))
        world.recognize = { _ in "Made-up secret line\nAnother made-up line" }
        let model = makeModel(world)
        model.perform(.copyText)
        world.recognize = { _ in "" }
        model.perform(.copyText)
        world.recognize = { _ in throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: "/samples/Sample 0.png"]) }
        model.perform(.copyText)

        #expect(world.log == [
            "text copied: 2 line(s), read in 0 ms",
            "text: none found, read in 0 ms",
            "text: could not be read (NSCocoaErrorDomain 259)",
        ])
        for line in world.log {
            #expect(!line.contains("Sample"))
            #expect(!line.contains("made-up"))
            #expect(!line.contains("/"))
        }
    }

    @Test func theRightClickMenuReadsTheScreenshotItIsOn() {
        let world = World(samples(3))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world)

        model.copyText(of: model.screenshots[2])
        #expect(world.readText == ["Sample 2.png"])
        #expect(world.copiedText == ["Made-up text"])
        #expect(model.selection == 0)
    }
}

@Suite struct ScreenshotTrashTests {
    @Test func theSelectedScreenshotGoesToTheTrashAndTheNextTakesItsPlace() {
        let world = World(samples(4))
        let model = makeModel(world)
        model.selection = 1
        let reads = world.folderReads

        model.perform(.trash)

        #expect(world.trashed == ["Sample 1.png"])
        #expect(model.screenshots.map(\.url.lastPathComponent) == ["Sample 0.png", "Sample 2.png", "Sample 3.png"])
        #expect(model.selection == 1)
        #expect(model.selectedScreenshot?.url.lastPathComponent == "Sample 2.png")
        #expect(model.status == "Moved to Trash")
        #expect(model.state == .loaded)
        // The panel stays open, and the folder is looked at again.
        #expect(world.closes == 0)
        #expect(world.folderReads == reads + 1)
    }

    @Test func afterTheLastOneThePreviousIsSelected() {
        let world = World(samples(3))
        let model = makeModel(world)
        model.selection = 2

        model.perform(.trash)

        #expect(world.trashed == ["Sample 2.png"])
        #expect(model.selection == 1)
        #expect(model.selectedScreenshot?.url.lastPathComponent == "Sample 1.png")
    }

    @Test func aRecordingGoesTheSameWay() {
        let world = World(samples(3, recordingAt: 0))
        let model = makeModel(world)

        model.perform(.trash)

        #expect(world.trashed == ["Sample 0.mov"])
        #expect(model.screenshots.count == 2)
        #expect(world.log == ["moved to the Trash: 1 recording"])
    }

    @Test func withTheOnlyOneGoneThePanelSaysThereAreNone() {
        let world = World(samples(1))
        let model = makeModel(world)
        model.perform(.togglePreview)

        model.perform(.trash)

        #expect(model.screenshots.isEmpty)
        #expect(model.selection == nil)
        #expect(model.state == .empty)
        #expect(!model.isPreviewing)
        // Nothing is selected now, so the key does nothing more.
        model.perform(.trash)
        #expect(world.trashed == ["Sample 0.png"])
    }

    /// A file the Trash will not take stays listed, and the footer says so.
    @Test func whenItCannotBeMovedNothingChanges() {
        let world = World(samples(3))
        world.trash = { _ in throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/samples/Sample 0.png"]) }
        let model = makeModel(world)
        let reads = world.folderReads

        model.perform(.trash)

        #expect(world.trashed.isEmpty)
        #expect(model.screenshots.count == 3)
        #expect(model.selection == 0)
        #expect(model.status == "Could not move to the Trash")
        #expect(world.folderReads == reads)
        #expect(world.log == ["not moved to the Trash (NSCocoaErrorDomain 513)"])
    }

    /// From the right-click menu, on a screenshot that is not the selected one: the
    /// selection stays on the screenshot it was on.
    @Test func trashingAnotherScreenshotKeepsTheSelectionOnItsFile() {
        let world = World(samples(4))
        let model = makeModel(world)
        model.selection = 2

        model.trash(model.screenshots[0])

        #expect(world.trashed == ["Sample 0.png"])
        #expect(model.selectedScreenshot?.url.lastPathComponent == "Sample 2.png")
        #expect(model.selection == 1)
    }

    @Test func aScreenshotThatIsNoLongerListedIsLeftAlone() {
        let world = World(samples(2))
        let model = makeModel(world)
        let gone = Screenshot(url: URL(fileURLWithPath: "/samples/Gone.png"), date: Date())

        model.trash(gone)

        #expect(world.trashed.isEmpty)
        #expect(model.status == nil)
    }

    /// With made-up files in a temporary folder, and a folder of the test's standing
    /// in for the Trash: the file is moved, whole, and the panel no longer lists it.
    /// The real Trash is not used by any test: it is the user's.
    @Test func theFileIsMovedAndNotDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Desktop", isDirectory: true)
        let standInTrash = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: standInTrash, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (index, name) in ["Screenshot one.png", "Screenshot two.png"].enumerated() {
            let file = folder.appendingPathComponent(name)
            try MadeUpTextPicture.png(showing: ["Made-up \(index)"]).write(to: file)
            let date = Date(timeIntervalSinceNow: TimeInterval(-60 * (index + 1)))
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
        }
        let bytes = try Data(contentsOf: folder.appendingPathComponent("Screenshot one.png"))

        var environment = ScreenshotBrowserModel.Environment()
        environment.location = { (folder, nil) }
        environment.find = { folder, prefix in try ScreenshotFinder.recent(in: folder, namePrefix: prefix, limit: 30) }
        environment.inBackground = { $0() }
        environment.onMain = { $0() }
        environment.after = { _, _ in }
        environment.log = { _ in }
        environment.trash = { file in
            try FileManager.default.moveItem(at: file, to: standInTrash.appendingPathComponent(file.lastPathComponent))
        }
        let model = ScreenshotBrowserModel(environment: environment)
        model.reload()
        #expect(model.screenshots.map(\.url.lastPathComponent) == ["Screenshot one.png", "Screenshot two.png"])

        model.perform(.trash)

        #expect(model.screenshots.map(\.url.lastPathComponent) == ["Screenshot two.png"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Screenshot two.png"])
        #expect(try Data(contentsOf: standInTrash.appendingPathComponent("Screenshot one.png")) == bytes)
    }

    /// What the app itself does with the file: it asks the system to move it to the
    /// Trash, and asks for nothing that deletes.
    @Test func theAppAsksForTheTrashAndNeverForADeletion() throws {
        final class Watched: FileManager {
            var trashed: [URL] = []
            var removed: [String] = []

            override func trashItem(at url: URL, resultingItemURL outResultingURL: AutoreleasingUnsafeMutablePointer<NSURL?>?) throws {
                trashed.append(url)
            }

            override func removeItem(at url: URL) throws {
                removed.append(url.path)
            }

            override func removeItem(atPath path: String) throws {
                removed.append(path)
            }
        }
        let fileManager = Watched()
        let file = URL(fileURLWithPath: "/samples/Sample 0.png")

        try ScreenshotTrash.move(file, using: fileManager)

        #expect(fileManager.trashed == [file])
        #expect(fileManager.removed.isEmpty)
    }
}

@Suite struct ScreenshotPreviewTests {
    @Test func spaceShowsTheSelectedScreenshotAndSpaceGoesBack() {
        let world = World(samples(3))
        let model = makeModel(world)
        #expect(!model.isPreviewing)

        model.perform(.togglePreview)
        #expect(model.isPreviewing)
        #expect(world.closes == 0)

        model.perform(.togglePreview)
        #expect(!model.isPreviewing)
        #expect(model.selection == 0)
        #expect(world.closes == 0)
    }

    /// Escape leaves the full-size view first. The panel stays, with the keyboard, on
    /// the same screenshot. Only the next Escape closes it.
    @Test func escapeLeavesTheFullSizeViewBeforeItClosesThePanel() {
        let world = World(samples(3))
        let model = makeModel(world)
        model.selection = 2
        model.perform(.togglePreview)

        model.perform(.close)
        #expect(!model.isPreviewing)
        #expect(world.closes == 0)
        #expect(model.selection == 2)

        model.perform(.close)
        #expect(world.closes == 1)
    }

    @Test func theArrowsMoveOnWhileItIsUp() {
        let world = World(samples(4, recordingAt: 1))
        let model = makeModel(world)
        model.perform(.togglePreview)

        model.perform(.move(.right))
        #expect(model.isPreviewing)
        #expect(model.selectedScreenshot?.isRecording == true)
        model.perform(.move(.left))
        #expect(model.selection == 0)
        #expect(model.isPreviewing)
    }

    @Test func theOtherKeysActOnWhatIsShown() {
        let world = World(samples(3))
        world.recognize = { _ in "Made-up text" }
        let model = makeModel(world)
        model.selection = 1
        model.perform(.togglePreview)

        model.perform(.copyText)
        #expect(world.copiedText == ["Made-up text"])
        #expect(model.isPreviewing)

        model.perform(.trash)
        #expect(world.trashed == ["Sample 1.png"])
        #expect(model.isPreviewing)
        #expect(model.selectedScreenshot?.url.lastPathComponent == "Sample 2.png")

        model.perform(.copy)
        #expect(world.copied == ["Sample 2.png"])
        #expect(world.closes == 1)
    }

    @Test func withNothingListedThereIsNothingToShow() {
        let world = World([])
        let model = makeModel(world)
        model.perform(.togglePreview)
        #expect(!model.isPreviewing)
    }
}

// MARK: - How long a recording runs

@Suite struct RecordingDurationLoadingTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func aRecordingSaysHowLongItRuns() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let short = Screenshot(url: folder.appendingPathComponent("Short.mov"), date: Date())
        let long = Screenshot(url: folder.appendingPathComponent("Long.mov"), date: Date())
        try SampleMovie.write(to: short.url, seconds: 14)
        try SampleMovie.write(to: long.url, seconds: 65)
        let store = ThumbnailStore()
        #expect(store.cachedDuration(short) == nil)

        #expect(await store.loadDuration(short) == "0:14")
        #expect(await store.loadDuration(long) == "1:05")
        // Asked once: after that it is at hand without the file being read again.
        #expect(store.cachedDuration(short) == "0:14")
        #expect(store.cachedDuration(long) == "1:05")
        // And with it, how large the recording's picture is, for the full-size view.
        #expect(store.cachedPixelSize(short) == CGSize(width: 640, height: 400))

        store.forgetEverything()
        #expect(store.cachedDuration(short) == nil)
        #expect(store.cachedPixelSize(short) == nil)
    }

    /// Making a picture's thumbnail also notes the picture's own size, so that the
    /// full-size view has its frame before the whole file has been read.
    @Test func aPicturesOwnSizeIsKnownOnceItsThumbnailIsMade() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = Screenshot(url: folder.appendingPathComponent("Sample.png"), date: Date())
        try MadeUpTextPicture.png(showing: ["Made-up", "Lines"]).write(to: picture.url)
        let store = ThumbnailStore()
        #expect(store.cachedPixelSize(picture) == nil)

        #expect(store.load(picture) != nil)
        #expect(store.cachedPixelSize(picture) == CGSize(width: 1000, height: 240))
    }

    @Test func aPictureAndAFileThatIsNoMovieHaveNoLength() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = Screenshot(url: folder.appendingPathComponent("Sample.png"), date: Date())
        try MadeUpTextPicture.png(showing: ["Made-up"]).write(to: picture.url)
        let broken = Screenshot(url: folder.appendingPathComponent("Broken.mov"), date: Date())
        try Data("not a movie".utf8).write(to: broken.url)
        let missing = Screenshot(url: folder.appendingPathComponent("Missing.mov"), date: Date())
        let store = ThumbnailStore()

        #expect(await store.loadDuration(picture) == nil)
        #expect(await store.loadDuration(broken) == nil)
        #expect(await store.loadDuration(missing) == nil)
        #expect(store.cachedDuration(broken) == nil)
    }

    @Test func theFullSizeViewGetsThePictureAtItsOwnSizeAndAFrameOfARecording() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = Screenshot(url: folder.appendingPathComponent("Sample.png"), date: Date())
        try MadeUpTextPicture.png(showing: ["Made-up", "Lines"]).write(to: picture.url)
        let recording = Screenshot(url: folder.appendingPathComponent("Recording.mov"), date: Date())
        try SampleMovie.write(to: recording.url, width: 640, height: 400)

        let full = try #require(await ThumbnailStore.fullSize(of: picture))
        #expect(full.width == 1000)
        #expect(full.height == 240)
        let frame = try #require(await ThumbnailStore.fullSize(of: recording))
        #expect(frame.width == 640)
        #expect(frame.height == 400)
        let missing = Screenshot(url: folder.appendingPathComponent("Missing.png"), date: Date())
        #expect(await ThumbnailStore.fullSize(of: missing) == nil)
    }
}

@MainActor
@Suite struct ScreenshotPolishDrawingTests {
    private func drawing(_ state: String) throws -> NSBitmapImageRep {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("\(state).png")
        #expect(ScreenshotPanelSnapshot.run(to: file.path, state: state) == 0)
        return try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
    }

    /// How many pixels in a rectangle, given in the panel's points from its top left,
    /// pass a test of their colour.
    private func count(in rect: CGRect, of drawn: NSBitmapImageRep, where passes: (NSColor) -> Bool) -> Int {
        let scale = CGFloat(drawn.pixelsWide) / ScreenshotBrowserView.size.width
        var found = 0
        for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                if let colour = drawn.colorAt(x: x, y: y), passes(colour) {
                    found += 1
                }
            }
        }
        return found
    }

    private func differs(_ a: NSColor, from b: NSColor) -> Bool {
        abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent) > 0.02
    }

    private func isDark(_ colour: NSColor) -> Bool {
        colour.redComponent + colour.greenComponent + colour.blueComponent < 1.2
    }

    /// Drawn off-screen with made-up pictures: in the full-size view the grid is gone,
    /// the place of its first row is bare, and the picture stands in the middle.
    @Test(arguments: ["preview", "recording"])
    func theFullSizeViewTakesTheGridsPlace(_ state: String) throws {
        let list = try drawing("list")
        let preview = try drawing(state)
        #expect(preview.pixelsWide == list.pixelsWide)
        #expect(preview.pixelsHigh == list.pixelsHigh)
        let background = try #require(list.colorAt(x: 2, y: 2))
        let scale = CGFloat(list.pixelsWide) / ScreenshotBrowserView.size.width
        let pixelsPerSquarePoint = Int(scale * scale)

        // The top of the first two cells: in the grid, the selected cell's fill and
        // the tops of two thumbnails. In the full-size view, nothing.
        let firstRow = CGRect(x: 24, y: 24, width: 300, height: 20)
        #expect(count(in: firstRow, of: list) { differs($0, from: background) } > 1000 * pixelsPerSquarePoint)
        #expect(count(in: firstRow, of: preview) { differs($0, from: background) } == 0)
        // The middle of the room above the footer holds the picture.
        let middle = CGRect(x: ScreenshotBrowserView.size.width / 2 - 100, y: 160, width: 200, height: 200)
        #expect(count(in: middle, of: preview) { differs($0, from: background) } > 2000 * pixelsPerSquarePoint)
    }

    /// The pill is small, dark and in the lower right corner of a recording's picture.
    /// The made-up list has its first recording third in the first row.
    @Test func aRecordingsThumbnailCarriesItsLength() throws {
        let list = try drawing("list")
        let scale = CGFloat(list.pixelsWide) / ScreenshotBrowserView.size.width
        let pixelsPerSquarePoint = Int(scale * scale)
        // The third cell spans x 382...550 and y 22...134. Its picture, 640 by 400, is
        // fitted into the cell less 9 points all round: 150 by 93.75, from x 391 and
        // y 31. The pill sits 4 points inside the picture's lower right corner.
        let corner = CGRect(x: 500, y: 106, width: 37, height: 15)
        #expect(count(in: corner, of: list, where: isDark) > 100 * pixelsPerSquarePoint)

        // The same corner of a still picture's thumbnail has no pill: the first cell,
        // whose picture, a white window 1200 by 800, is 141 points wide from x 35.5.
        let cornerOfAPicture = CGRect(x: 136, y: 106, width: 37, height: 15)
        #expect(count(in: cornerOfAPicture, of: list, where: isDark) < 20 * pixelsPerSquarePoint)
    }

    @Test func theFooterCanBeDrawnWithItsWord() throws {
        let status = try drawing("status")
        #expect(status.pixelsWide >= Int(ScreenshotBrowserView.size.width))
    }
}
