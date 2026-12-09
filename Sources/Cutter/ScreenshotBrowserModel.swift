import AppKit
import CutterCore

/// The state behind the recent-screenshots panel: what is listed, what is selected, and
/// what the keys do.
///
/// The screenshot folder is read only in `reload()`, which the panel calls when it opens.
/// Nothing here runs at launch, so macOS asks for access to the folder the first time the
/// panel is used and not before.
final class ScreenshotBrowserModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded
        case empty
        /// macOS did not let Cutter read the folder.
        case notAllowed
        case failed(String)
    }

    enum Command: Equatable {
        case move(GridSelection.Move)
        /// Mark up the screenshot: draw on it, crop it. A recording is opened instead.
        case edit
        case open
        case copy
        /// Read the text in the picture and copy it.
        case copyText
        case reveal
        /// Move the file to the Trash.
        case trash
        /// Show the selected screenshot at full size in place of the grid, or go back.
        case togglePreview
        /// Leave the full-size view if it is up, and close the panel otherwise.
        case close
    }

    /// Everything the model does to the world, replaceable in tests.
    struct Environment {
        /// The screenshot folder and file-name prefix macOS is set to.
        var location: () -> (folder: URL, namePrefix: String?) = { ScreenshotLocation.current() }
        var find: (URL, String?) throws -> [Screenshot] = { folder, namePrefix in
            let found = try ScreenshotFinder.look(
                in: folder,
                namePrefix: namePrefix,
                limit: ScreenshotBrowserModel.limit,
                names: .system()
            )
            // Numbers and ages only, never a name: enough to tell a screenshot that is not
            // in the folder yet from one that is there and left out.
            NSLog("Cutter: screenshots read: %@", found.survey.summary())
            return found.screenshots
        }
        /// Reading the folder waits for the user's answer when macOS asks for access, so
        /// it must not happen on the main thread.
        var inBackground: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
        var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
        var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
        /// Opens the picture for marking up. Set by the panel's controller.
        var edit: (URL) -> Void = { NSWorkspace.shared.open($0) }
        var copy: (URL) -> Void = { ScreenshotClipboard.copy($0) }
        /// Reads the text in a picture, on this Mac. Takes a moment; runs in the background.
        var recognizeText: (URL) throws -> String = { try TextRecognizer.text(in: $0) }
        var copyText: (String) -> Void = { ScreenshotClipboard.copy(text: $0) }
        /// Moves the file to the Trash, from where it can be put back. Never deletes it.
        var trash: (URL) throws -> Void = { try ScreenshotTrash.move($0) }
        /// Runs something on the main thread a little later: a status line going away.
        var after: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        var now: () -> Date = { Date() }
        /// Outcomes, counts and times; never a name, a path or any text that was read.
        var log: (String) -> Void = { NSLog("Cutter: screenshots: %@", $0) }
        var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        var close: () -> Void = {}
        /// A screenshot is being dragged out of the panel.
        var dragBegan: () -> Void = {}
    }

    /// How many screenshots the panel lists.
    static let limit = 30
    static let columns = 5
    /// How long a word about what was just done stays in the footer.
    static let statusDuration: TimeInterval = 2

    @Published private(set) var state: State = .loading
    @Published private(set) var screenshots: [Screenshot] = []
    @Published private(set) var folder: URL?
    @Published var selection: Int?
    /// Goes up when a file's contents have changed, so that its thumbnail is made again.
    @Published private(set) var picturesVersion = 0
    /// A word in the footer about what was just done: "Copied text", "No text found".
    @Published private(set) var status: String?
    /// Whether the selected screenshot is shown at full size in place of the grid.
    @Published private(set) var isPreviewing = false
    /// Whether the text of a picture is being read right now.
    @Published private(set) var isReadingText = false

    var environment: Environment
    /// Called on the main thread after each look into the folder that worked.
    var onListed: (() -> Void)?
    private var generation = 0
    private var statusNumber = 0

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    var selectedScreenshot: Screenshot? {
        selection.flatMap { screenshots.indices.contains($0) ? screenshots[$0] : nil }
    }

    /// Reads the folder again. When the list arrives, the given file is selected if it
    /// is in it, and the newest screenshot otherwise. A list from an earlier look stays
    /// up meanwhile, so that reopening the panel does not flash empty.
    func reload(selecting file: URL? = nil) {
        read(selecting: file, keepingSelection: false)
    }

    /// Reads the folder again while the panel is open, because something in it changed.
    /// What is selected stays selected: the newest when the newest was, so that a
    /// screenshot that has just landed is the one Return acts on, and otherwise the
    /// same screenshot wherever it now sits.
    func refresh() {
        read(selecting: nil, keepingSelection: true)
    }

    private func read(selecting file: URL?, keepingSelection: Bool) {
        generation += 1
        let request = generation
        if screenshots.isEmpty {
            state = .loading
        }
        let environment = self.environment

        environment.inBackground { [weak self] in
            let location = environment.location()
            let result = Result { try environment.find(location.folder, location.namePrefix) }
            environment.onMain {
                // A newer request has been made since; its answer is the one that counts.
                guard let self, request == self.generation else {
                    return
                }
                self.folder = location.folder
                switch result {
                case .success(let screenshots):
                    var file = file
                    if keepingSelection, let selection = self.selection, selection > 0 {
                        file = self.selectedScreenshot?.url
                    }
                    if self.screenshots != screenshots {
                        self.screenshots = screenshots
                    }
                    let wanted = file.flatMap { file in
                        screenshots.firstIndex { $0.url.standardizedFileURL.path == file.standardizedFileURL.path }
                    }
                    self.selection = screenshots.isEmpty ? nil : (wanted ?? 0)
                    self.state = screenshots.isEmpty ? .empty : .loaded
                    self.onListed?()
                case .failure(let error):
                    self.screenshots = []
                    self.selection = nil
                    self.state = Self.isPermissionError(error) ? .notAllowed : .failed(error.localizedDescription)
                }
            }
        }
    }

    func perform(_ command: Command) {
        switch command {
        case .move(let move):
            selection = GridSelection.index(after: move, from: selection, count: screenshots.count, columns: Self.columns)
        case .edit:
            if let screenshot = selectedScreenshot {
                edit(screenshot)
            }
        case .open:
            act(on: selectedScreenshot, environment.open)
        case .copy:
            act(on: selectedScreenshot, environment.copy)
        case .copyText:
            if let screenshot = selectedScreenshot {
                copyText(of: screenshot)
            }
        case .reveal:
            act(on: selectedScreenshot, environment.reveal)
        case .trash:
            if let screenshot = selectedScreenshot {
                trash(screenshot)
            }
        case .togglePreview:
            isPreviewing = !isPreviewing && selectedScreenshot != nil
        case .close:
            if isPreviewing {
                isPreviewing = false
            } else {
                environment.close()
            }
        }
    }

    /// Opens, copies or reveals one screenshot and closes the panel: the job is done, and
    /// the app the user came from gets the keyboard back.
    func open(_ screenshot: Screenshot) {
        act(on: screenshot, environment.open)
    }

    /// Marks up a screenshot. A recording cannot be drawn on, so it is opened in its
    /// app, where it can be trimmed.
    ///
    /// The editor is a window of its own and takes the keyboard. It comes up before the
    /// panel goes: the panel, on closing, sends Cutter to the background when Cutter has
    /// no other window, and that must not catch the editor.
    func edit(_ screenshot: Screenshot) {
        if screenshot.isRecording {
            environment.open(screenshot.url)
        } else {
            environment.edit(screenshot.url)
        }
        environment.close()
    }

    /// A file shown here has new contents.
    func picturesChanged() {
        picturesVersion += 1
    }

    /// The panel is being shown anew: nothing is left over from the last time.
    func beginSession() {
        isPreviewing = false
        statusNumber += 1
        status = nil
    }

    /// Reads the text in a screenshot and copies it. The panel stays open, and its
    /// footer says how it went. A recording has no text to read.
    func copyText(of screenshot: Screenshot) {
        guard !screenshot.isRecording else {
            show(status: "No text in a recording")
            return
        }
        guard !isReadingText else {
            return
        }
        isReadingText = true
        show(status: "Reading text…", lasting: false)
        let environment = self.environment
        let began = environment.now()
        environment.inBackground { [weak self] in
            let result = Result { try environment.recognizeText(screenshot.url) }
            environment.onMain {
                let milliseconds = Int((environment.now().timeIntervalSince(began) * 1000).rounded())
                self?.isReadingText = false
                switch result {
                case .success(let text) where !text.isEmpty:
                    environment.copyText(text)
                    environment.log("text copied: \(TextRecognizer.lineCount(of: text)) line(s), read in \(milliseconds) ms")
                    self?.show(status: "Copied text")
                case .success:
                    environment.log("text: none found, read in \(milliseconds) ms")
                    self?.show(status: "No text found")
                case .failure(let error):
                    environment.log("text: could not be read (\((error as NSError).domain) \((error as NSError).code))")
                    self?.show(status: "Could not read the text")
                }
            }
        }
    }

    /// Moves a screenshot or recording to the Trash. It leaves the list at once, and
    /// the one that takes its place is selected, as in Finder.
    func trash(_ screenshot: Screenshot) {
        guard let index = screenshots.firstIndex(of: screenshot) else {
            return
        }
        do {
            try environment.trash(screenshot.url)
        } catch {
            environment.log("not moved to the Trash (\((error as NSError).domain) \((error as NSError).code))")
            show(status: "Could not move to the Trash")
            return
        }
        environment.log("moved to the Trash: 1 \(screenshot.isRecording ? "recording" : "screenshot")")
        let selected = selectedScreenshot
        screenshots.remove(at: index)
        if let selected, selected != screenshot, let stillThere = screenshots.firstIndex(of: selected) {
            selection = stillThere
        } else {
            selection = screenshots.isEmpty ? nil : min(index, screenshots.count - 1)
        }
        if screenshots.isEmpty {
            state = .empty
            isPreviewing = false
        }
        show(status: "Moved to Trash")
        // The folder is looked at again: with one gone, an older one may now be listed.
        refresh()
    }

    /// Puts a word in the footer. It goes away by itself, unless something is under way
    /// that ends with a word of its own.
    private func show(status: String, lasting: Bool = true) {
        statusNumber += 1
        let number = statusNumber
        self.status = status
        guard lasting else {
            return
        }
        environment.after(Self.statusDuration) { [weak self] in
            if let self, self.statusNumber == number {
                self.status = nil
            }
        }
    }

    func copy(_ screenshot: Screenshot) {
        act(on: screenshot, environment.copy)
    }

    func reveal(_ screenshot: Screenshot) {
        act(on: screenshot, environment.reveal)
    }

    /// The screenshot at this index is being dragged out. It becomes the selection, and
    /// the panel is told, so that it can close when the drag is over.
    func dragBegan(at index: Int) {
        if screenshots.indices.contains(index) {
            selection = index
        }
        environment.dragBegan()
    }

    private func act(on screenshot: Screenshot?, _ action: (URL) -> Void) {
        guard let screenshot else {
            return
        }
        action(screenshot.url)
        environment.close()
    }

    /// What a key press in the panel means, or nil when the panel has no use for it.
    static func command(for event: NSEvent) -> Command? {
        guard event.type == .keyDown else {
            return nil
        }
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        let character = event.charactersIgnoringModifiers?.lowercased()

        switch (modifiers, event.keyCode) {
        case ([], KeyCode.leftArrow): return .move(.left)
        case ([], KeyCode.rightArrow): return .move(.right)
        case ([], KeyCode.upArrow): return .move(.up)
        case ([], KeyCode.downArrow): return .move(.down)
        case ([], KeyCode.home), ([.command], KeyCode.upArrow): return .move(.first)
        case ([], KeyCode.end), ([.command], KeyCode.downArrow): return .move(.last)
        case ([], KeyCode.returnKey), ([], KeyCode.keypadEnter): return .open
        case ([.command], KeyCode.returnKey), ([.command], KeyCode.keypadEnter): return .reveal
        case ([], KeyCode.escape): return .close
        case ([], KeyCode.space): return .togglePreview
        case ([.command], KeyCode.delete): return .trash
        default: break
        }
        guard modifiers == [.command] else {
            return nil
        }
        switch character {
        case "e": return .edit
        case "c": return .copy
        case "t": return .copyText
        case "r": return .reveal
        case "o": return .open
        case "w": return .close
        default: return nil
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(EPERM) || error.code == Int(EACCES) {
            return true
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }
}

/// Puts a screenshot on the clipboard both as a file and as a picture, so it pastes into
/// Finder and mail as a file and into chats, documents and image editors as an image. A
/// recording goes on as a file only.
enum ScreenshotClipboard {
    static func copy(_ url: URL, to pasteboard: NSPasteboard = .general) {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        let isRecording = ScreenshotFinder.recordingExtensions.contains(url.pathExtension.lowercased())
        if !isRecording, let data = try? Data(contentsOf: url) {
            if url.pathExtension.lowercased() == "png" {
                item.setData(data, forType: .png)
            } else if let tiff = NSImage(data: data)?.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// Puts text on the clipboard: what was read in a picture.
    static func copy(text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// Moves a screenshot to the Trash, as Finder's Move to Trash does: the file can be put
/// back from there. Nothing here deletes a file.
enum ScreenshotTrash {
    static func move(_ file: URL, using fileManager: FileManager = .default) throws {
        try fileManager.trashItem(at: file, resultingItemURL: nil)
    }
}
