import AppKit
import SwiftUI

/// Shows and hides the recent-screenshots panel.
///
/// The panel holds the keyboard while it is open, so the rule here is to let go at the
/// first sign that the user's attention is elsewhere. It closes when it loses the
/// keyboard for any reason, on a click anywhere else, when another app comes forward,
/// when a drag out of it ends, and when reading the folder takes too long. It never
/// takes the keyboard back by itself and never makes Cutter the active app. The rules
/// every such panel shares are in `KeyboardPanelController`.
final class ScreenshotPanelController: KeyboardPanelController {
    /// How long the panel waits for the folder to be read before it gives up. Reading
    /// takes milliseconds, except when macOS is asking whether Cutter may read the folder.
    static let loadingPatience: TimeInterval = 4

    let model: ScreenshotBrowserModel
    /// Whether a mouse button is held, which is how the end of a drag is noticed.
    var isMouseButtonDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    private let thumbnails = ThumbnailStore()
    private let markup = ScreenshotMarkupController()
    private var loadingTimer: Timer?
    private var dragTimer: Timer?
    private var folderWatcher: FolderWatcher?
    private var watchedFolder: URL?

    init() {
        model = ScreenshotBrowserModel()
        super.init(name: "screenshots panel")
        model.environment.close = { [weak self] in
            self?.close(.command)
        }
        model.environment.dragBegan = { [weak self] in
            self?.dragBegan()
        }
        model.environment.edit = { [weak self] file in
            self?.markup.edit(file)
        }
        markup.onSaved = { [weak self] _ in
            self?.thumbnails.forgetEverything()
            self?.model.picturesChanged()
        }
        markup.onClosed = { [weak self] file in
            self?.markupEnded(with: file)
        }
        model.onListed = { [weak self] in
            self?.watchTheFolder()
        }
    }

    /// Opens a screenshot in Markup without the panel having been up: one that was
    /// captured a moment ago. Done leads to the panel, with it selected, as ever.
    func markUp(_ file: URL) {
        markup.edit(file)
    }

    override func open() {
        show()
    }

    /// Marking up a screenshot ended, with Done, with Cancel or by closing its window.
    /// The panel comes back with that screenshot selected, so that an edit ends where it
    /// began.
    ///
    /// Cutter is the active app at this point: it came forward for the editor. The panel
    /// closes by the same rules as ever, and on closing sends Cutter to the background
    /// again, which gives the keyboard to the app that was in front before.
    func markupEnded(with file: URL) {
        NSLog("Cutter: markup: back to the screenshots panel")
        show(selecting: file)
    }

    /// Shows the panel with the newest screenshot selected, or the given one.
    func show(selecting file: URL? = nil) {
        // The screenshots are read here and nowhere else, so that the first use of the
        // panel is the moment macOS asks whether Cutter may read the folder.
        model.beginSession()
        model.reload(selecting: file)

        present()
    }

    override func sessionDidBegin() {
        let timer = Timer(timeInterval: Self.loadingPatience, repeats: false) { [weak self] _ in
            self?.loadingPatienceRanOut()
        }
        RunLoop.main.add(timer, forMode: .common)
        loadingTimer = timer
        if listensToTheSystem {
            // A folder already read on an earlier opening can be watched from the start.
            watchTheFolder()
        }
    }

    override func sessionDidEnd() {
        loadingTimer?.invalidate()
        loadingTimer = nil
        dragTimer?.invalidate()
        dragTimer = nil
        folderWatcher?.stop()
        folderWatcher = nil
        watchedFolder = nil
    }

    override func makeContent() -> (view: NSView, size: CGSize) {
        (NSHostingView(rootView: ScreenshotBrowserView(model: model, thumbnails: thumbnails)), ScreenshotBrowserView.size)
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard let command = ScreenshotBrowserModel.command(for: event) else {
            return false
        }
        model.perform(command)
        return true
    }

    // MARK: - Reasons to close

    func loadingPatienceRanOut() {
        if model.state == .loading {
            close(.slowLoading)
        }
    }

    /// A drag out of the panel involves no click elsewhere and leaves the panel holding
    /// the keyboard, while the user's next move is in the app the screenshot went to. So
    /// the panel closes once the mouse button is let go.
    func dragBegan() {
        guard isOpen, dragTimer == nil else {
            return
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.checkWhetherDragEnded()
        }
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
    }

    func checkWhetherDragEnded() {
        if dragTimer != nil, !isMouseButtonDown() {
            close(.dragEnded)
        }
    }

    // MARK: - Screenshots that land while the panel is open

    /// With the corner preview on, macOS saves a screenshot only when the preview has
    /// gone, which can be after the panel has read the folder. So while the panel is
    /// open, and only then, the folder is watched and read again when something lands.
    ///
    /// Watching starts after the first look into the folder has worked, when it is
    /// known that Cutter may read it: asking for the folder must not hold up the main
    /// thread while macOS has a question up.
    private func watchTheFolder() {
        guard isOpen, listensToTheSystem, let folder = model.folder, watchedFolder != folder else {
            return
        }
        folderWatcher?.stop()
        folderWatcher = FolderWatcher(folder: folder) { [weak self] in
            self?.folderChanged()
        }
        watchedFolder = folderWatcher == nil ? nil : folder
    }

    func folderChanged() {
        guard isOpen else {
            return
        }
        model.refresh()
    }
}
