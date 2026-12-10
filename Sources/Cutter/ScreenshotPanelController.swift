import AppKit
import CutterCore
import SwiftUI

/// Shows and hides the recent-screenshots panel.
///
/// The panel holds the keyboard while it is open, so the rule here is to let go at the
/// first sign that the user's attention is elsewhere. It closes when it loses the
/// keyboard for any reason, on a click anywhere else, when another app comes forward,
/// and when reading the folder takes too long. It never makes Cutter the active app.
/// The rules every such panel shares are in `KeyboardPanelController`.
///
/// While a screenshot is dragged out of it, the panel is set aside, so that the
/// screenshot can be dropped on what lay under it. A drop that is taken leaves it
/// closed. A drag that nothing takes brings it back as it was, which is the one time
/// the panel takes the keyboard without being asked for.
final class ScreenshotPanelController: KeyboardPanelController {
    /// How long the panel waits for the folder to be read before it gives up. Reading
    /// takes milliseconds, except when macOS is asking whether Cutter may read the folder.
    static let loadingPatience: TimeInterval = 4

    /// Where a drag out of the panel stands.
    enum DragState: Equatable {
        case none
        /// Asked for; the system has not taken it over yet, and the panel is still up.
        case starting
        /// The system has it. The panel was set aside when this began.
        case underWay
    }

    let model: ScreenshotBrowserModel
    /// Starts the system's drag. Tests put their own in its place: no test drags anything.
    lazy var startDrag: (ScreenshotDragRequest) -> Bool = { [unowned self] in dragSource.begin($0) }
    var now: () -> Date = { Date() }
    /// The screenshot whose cell is at this point of the panel's window, if one is.
    lazy var cellAt: (CGPoint) -> ScreenshotCells.Cell? = { [unowned self] point in
        guard let content = panel?.contentView else {
            return nil
        }
        return ScreenshotCells.cell(at: point, in: content)
    }
    /// Kinds, counts and times, never a file's name.
    var log: (String) -> Void = { NSLog("Cutter: screenshots panel: %@", $0) }
    private(set) var dragState = DragState.none

    private let thumbnails = ThumbnailStore()
    private let markup = ScreenshotMarkupController()
    private let dragSource = ScreenshotDragSource()
    private var tracker = DragOutTracker()
    private var dragged: Screenshot?
    private var dragBeganAt: Date?
    private var loadingTimer: Timer?
    private var folderWatcher: FolderWatcher?
    private var watchedFolder: URL?

    init() {
        model = ScreenshotBrowserModel()
        super.init(name: "screenshots panel")
        model.environment.close = { [weak self] in
            self?.close(.command)
        }
        dragSource.onBegan = { [weak self] in
            self?.dragSessionBegan()
        }
        dragSource.onEnded = { [weak self] operation in
            self?.dragSessionEnded(operation: operation)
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
        // A press does not outlast the panel it was made in. A drag does: it is the
        // reason the panel is set aside, and its end is still to come.
        tracker.released()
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

    // MARK: - Dragging a screenshot out

    /// The panel's own look at the mouse, next to what its views make of it: a press on
    /// a screenshot that moves a few points is a drag of it. Clicks, double clicks and
    /// the menu on a right click stay the views' business.
    override func handleMouse(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // A click with ⌃ held is a right click: the menu, never a drag.
            let onMenu = event.modifierFlags.contains(.control)
            let cell = onMenu || model.state != .loaded ? nil : cellAt(event.locationInWindow)
            mouseWentDown(on: cell, at: event.locationInWindow)
        case .leftMouseDragged:
            mouseMoved(to: event.locationInWindow, with: event)
        default:
            mouseCameUp()
        }
    }

    func mouseWentDown(on cell: ScreenshotCells.Cell?, at point: CGPoint) {
        tracker.pressed(on: isOpen ? cell : nil, at: point)
    }

    func mouseMoved(to point: CGPoint, with event: NSEvent? = nil) {
        if let cell = tracker.moved(to: point) {
            beginDrag(of: cell, with: event)
        }
    }

    func mouseCameUp() {
        tracker.released()
    }

    /// Hands the screenshot to the system to be dragged. The panel stays up until the
    /// system says the drag is under way.
    func beginDrag(of cell: ScreenshotCells.Cell, with event: NSEvent?) {
        guard isOpen, dragState == .none else {
            return
        }
        let screenshot = cell.screenshot
        model.select(screenshot)
        // The thumbnail if it is at hand, and the file's icon otherwise.
        let image = thumbnails.cached(screenshot) ?? NSWorkspace.shared.icon(forFile: screenshot.url.path)
        let request = ScreenshotDragRequest(
            screenshot: screenshot,
            image: image,
            frame: cell.pictureFrame(for: image.size),
            event: event,
            view: panel?.contentView
        )
        dragState = .starting
        dragged = screenshot
        if !startDrag(request) {
            dragState = .none
            dragged = nil
            log("drag not started: nothing to start it from")
        }
    }

    /// The system has the drag. The panel goes at once, so that the screenshot can be
    /// dropped on whatever lay under it.
    func dragSessionBegan() {
        guard dragState == .starting else {
            return
        }
        dragState = .underWay
        dragBeganAt = now()
        log("drag began: 1 \(dragged?.isRecording == true ? "recording" : "screenshot")")
        if isOpen {
            setAside()
        } else {
            log("the panel had closed before the drag began")
        }
    }

    /// The drag is over. Taken somewhere: the panel stays closed, as after Escape, and
    /// the keyboard is with the app the user dropped on. Taken nowhere, or cancelled:
    /// the panel is back as it was, with the dragged screenshot selected.
    ///
    /// Only a panel that this drag set aside is touched. One that closed for another
    /// reason, or was opened again meanwhile, stays as it is.
    func dragSessionEnded(operation: NSDragOperation) {
        guard dragState != .none else {
            return
        }
        let file = dragged?.url
        let milliseconds = dragBeganAt.map { Int((now().timeIntervalSince($0) * 1000).rounded()) }
        dragState = .none
        dragged = nil
        dragBeganAt = nil

        let outcome = operation.isEmpty ? "not taken" : "taken (\(ScreenshotDragSource.name(of: operation)))"
        log("drag ended\(milliseconds.map { " after \($0) ms" } ?? ""): \(outcome)")
        guard isSetAside else {
            log("the panel was not waiting for this drag and stays as it is")
            return
        }
        if operation.isEmpty {
            comeBack()
            // The list is looked at again without being taken down, in case a screenshot
            // landed meanwhile. The dragged one stays selected.
            model.reload(selecting: file)
        } else {
            stayAway(.dragEnded)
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
