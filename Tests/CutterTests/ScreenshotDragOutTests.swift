import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

private func samples(_ count: Int) -> [Screenshot] {
    (0..<count).map { index in
        Screenshot(
            url: URL(fileURLWithPath: "/samples/Sample \(index).\(index == 4 ? "mov" : "png")"),
            date: Date(timeIntervalSinceReferenceDate: TimeInterval(1_000 - index))
        )
    }
}

private func cell(_ screenshot: Screenshot) -> ScreenshotCells.Cell {
    ScreenshotCells.Cell(screenshot: screenshot, frame: CGRect(x: 22, y: 391, width: 168, height: 136))
}

/// A press that becomes a drag, and one that stays a click.
@Suite struct DragOutTrackerTests {
    private let sample = cell(samples(1)[0])

    @Test func aPressThatMovesAFewPointsIsADragOnce() {
        var tracker = DragOutTracker()
        tracker.pressed(on: sample, at: CGPoint(x: 100, y: 100))
        #expect(tracker.moved(to: CGPoint(x: 102, y: 101)) == nil)
        #expect(tracker.moved(to: CGPoint(x: 103, y: 103))?.screenshot == sample.screenshot)
        // The same press is not a second drag.
        #expect(tracker.moved(to: CGPoint(x: 140, y: 140)) == nil)
    }

    @Test func aClickAndADoubleClickAreNoDrag() {
        var tracker = DragOutTracker()
        for _ in 0..<2 {
            tracker.pressed(on: sample, at: CGPoint(x: 100, y: 100))
            #expect(tracker.moved(to: CGPoint(x: 101, y: 100)) == nil)
            tracker.released()
        }
        // The pointer moving on with the button up is not a drag either.
        #expect(tracker.moved(to: CGPoint(x: 300, y: 300)) == nil)
    }

    @Test func aPressBesideTheScreenshotsIsNeverADrag() {
        var tracker = DragOutTracker()
        tracker.pressed(on: nil, at: CGPoint(x: 100, y: 100))
        #expect(tracker.moved(to: CGPoint(x: 200, y: 200)) == nil)
    }

    @Test func theDistanceIsMeasuredFromWhereTheButtonWentDown() {
        var tracker = DragOutTracker()
        tracker.pressed(on: sample, at: CGPoint(x: 100, y: 100))
        // Many small moves that never get far.
        for step in 0..<20 {
            #expect(tracker.moved(to: CGPoint(x: 100 + CGFloat(step % 3), y: 100)) == nil)
        }
        #expect(tracker.moved(to: CGPoint(x: 100, y: 100 - DragOutTracker.slop)) != nil)
    }
}

/// Where the cells are, as AppKit finds them. The panel's contents are laid out in a
/// window that is never shown, with made-up files that do not exist.
@MainActor
@Suite struct ScreenshotCellsTests {
    private func laidOut(_ count: Int) -> (view: NSView, window: NSWindow, model: ScreenshotBrowserModel) {
        var environment = ScreenshotBrowserModel.Environment()
        let list = samples(count)
        environment.location = { (URL(fileURLWithPath: "/samples", isDirectory: true), nil) }
        environment.find = { _, _ in list }
        environment.inBackground = { $0() }
        environment.onMain = { $0() }
        let model = ScreenshotBrowserModel(environment: environment)
        model.reload()

        let view = NSHostingView(rootView: ScreenshotBrowserView(model: model, thumbnails: ThumbnailStore(), opaqueBackground: true))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: ScreenshotBrowserView.size), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return (view, window, model)
    }

    @Test func aPointOnACellFindsItsScreenshot() throws {
        let (view, window, model) = laidOut(12)
        defer { window.contentView = nil }
        let markers = ScreenshotCells.markers(in: view)
        #expect(markers.count == 12)

        for index in [0, 1, 4, 5, 11] {
            let marker = try #require(markers.first { $0.screenshot == model.screenshots[index] })
            let frame = marker.convert(marker.bounds, to: nil)
            #expect(frame.width == ScreenshotBrowserView.cellWidth)
            let found = ScreenshotCells.cell(at: CGPoint(x: frame.midX, y: frame.midY), in: view)
            #expect(found?.screenshot == model.screenshots[index])
            #expect(found?.frame == frame)
            // Its corners are still the cell; just outside is not.
            #expect(ScreenshotCells.cell(at: CGPoint(x: frame.minX + 1, y: frame.maxY - 1), in: view)?.screenshot == model.screenshots[index])
            #expect(ScreenshotCells.cell(at: CGPoint(x: frame.minX - 2, y: frame.midY), in: view)?.screenshot != model.screenshots[index])
        }
        // The cells are side by side, five to a row, the second row below the first.
        let frames = try (0..<6).map { index -> CGRect in
            let marker = try #require(markers.first { $0.screenshot == model.screenshots[index] })
            return marker.convert(marker.bounds, to: nil)
        }
        #expect(frames[1].minX > frames[0].maxX)
        #expect(frames[1].minY == frames[0].minY)
        #expect(frames[5].minX == frames[0].minX)
        #expect(frames[5].maxY < frames[0].minY)
    }

    @Test func theHeaderTheFooterAndTheGapsAreNoCell() throws {
        let (view, window, model) = laidOut(12)
        defer { window.contentView = nil }
        let size = ScreenshotBrowserView.size
        #expect(ScreenshotCells.cell(at: CGPoint(x: 100, y: size.height - 20), in: view) == nil)
        #expect(ScreenshotCells.cell(at: CGPoint(x: 100, y: 20), in: view) == nil)
        #expect(ScreenshotCells.cell(at: CGPoint(x: 5, y: size.height / 2), in: view) == nil)

        let markers = ScreenshotCells.markers(in: view)
        let first = try #require(markers.first { $0.screenshot == model.screenshots[0] })
        let second = try #require(markers.first { $0.screenshot == model.screenshots[1] })
        let gap = (first.convert(first.bounds, to: nil).maxX + second.convert(second.bounds, to: nil).minX) / 2
        #expect(ScreenshotCells.cell(at: CGPoint(x: gap, y: first.convert(first.bounds, to: nil).midY), in: view) == nil)
    }

    /// A cell that is partly scrolled under the footer can be pressed where it shows,
    /// and not where the footer covers it.
    @Test func onlyThePartOfACellThatShowsCounts() throws {
        let (view, window, _) = laidOut(20)
        defer { window.contentView = nil }
        let cut = try #require(ScreenshotCells.markers(in: view).first { marker in
            let seen = marker.bounds.intersection(marker.visibleRect)
            return !seen.isEmpty && seen.height < marker.bounds.height - 8 && seen.height > 8
        })
        let frame = cut.convert(cut.bounds, to: nil)
        let seen = cut.convert(cut.bounds.intersection(cut.visibleRect), to: nil)
        #expect(ScreenshotCells.cell(at: CGPoint(x: seen.midX, y: seen.midY), in: view)?.screenshot == cut.screenshot)
        // The part of its frame that is out of sight, below or above what shows.
        let hidden = seen.minY > frame.minY ? CGPoint(x: frame.midX, y: frame.minY + 2) : CGPoint(x: frame.midX, y: frame.maxY - 2)
        #expect(ScreenshotCells.cell(at: hidden, in: view) == nil)
    }

    /// The markers are there to be found. They take no click from the cell.
    @Test func aMarkerTakesNoClick() {
        let marker = ScreenshotCellMarkerView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        #expect(marker.hitTest(NSPoint(x: 50, y: 50)) == nil)
    }
}

/// What is offered on the drag.
@Suite struct ScreenshotDragSourceTests {
    @Test func otherAppsMayCopyAndNothingElse() {
        #expect(ScreenshotDragSource.operations(for: .outsideApplication) == .copy)
        #expect(ScreenshotDragSource.operations(for: .withinApplication) == [])
    }

    /// The drag carries the file as a file URL, which is what a drag from Finder carries.
    /// Written to a pasteboard of the test's own, never the clipboard.
    @Test func theFileGoesOnAsAFileURL() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let file = URL(fileURLWithPath: "/samples/Sample 1.png")
        #expect(pasteboard.writeObjects([file as NSURL]))
        #expect(pasteboard.types?.contains(.fileURL) == true)
        let read = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(read?.map(\.path) == [file.path])
    }

    @Test func theOutcomeIsNamedInAWord() {
        #expect(ScreenshotDragSource.name(of: []) == "none")
        #expect(ScreenshotDragSource.name(of: .copy) == "copy")
        #expect(ScreenshotDragSource.name(of: .move) == "move")
        #expect(ScreenshotDragSource.name(of: .link) == "link")
        #expect(ScreenshotDragSource.name(of: .generic) == "generic")
        #expect(ScreenshotDragSource.name(of: [.copy, .generic]) == "copy")
    }

    /// Without a mouse event and a view in a window there is nothing to start a drag from.
    @Test func nothingIsStartedWithoutAnEventAndAView() {
        let sample = cell(samples(1)[0])
        let request = ScreenshotDragRequest(
            screenshot: sample.screenshot, image: NSImage(size: NSSize(width: 10, height: 10)),
            frame: sample.frame, event: nil, view: nil
        )
        #expect(!ScreenshotDragSource().begin(request))
    }

    /// The source answers what the system asks of a drag's source: that it began, that
    /// it moved, how it ended, and whether held keys change what is offered. A session
    /// cannot be made in a test, so that these are called is not tested.
    @Test func theSourceAnswersWhatTheSystemAsksOfIt() {
        let source = ScreenshotDragSource()
        #expect(source.responds(to: #selector(NSDraggingSource.draggingSession(_:willBeginAt:))))
        #expect(source.responds(to: #selector(NSDraggingSource.draggingSession(_:movedTo:))))
        #expect(source.responds(to: #selector(NSDraggingSource.draggingSession(_:endedAt:operation:))))
        #expect(source.responds(to: #selector(NSDraggingSource.ignoreModifierKeys(for:))))
    }

    /// The picture that follows the pointer starts where the thumbnail is: in the top
    /// of the cell, with the picture's own shape.
    @Test func theDraggedPictureStartsWhereTheThumbnailIs() {
        let sample = cell(samples(1)[0])
        let top = CGRect(
            x: sample.frame.minX, y: sample.frame.maxY - ScreenshotBrowserView.cellHeight,
            width: ScreenshotBrowserView.cellWidth, height: ScreenshotBrowserView.cellHeight
        )
        for size in [CGSize(width: 336, height: 224), CGSize(width: 336, height: 80), CGSize(width: 120, height: 336), CGSize(width: 32, height: 32)] {
            let frame = sample.pictureFrame(for: size)
            #expect(top.insetBy(dx: 8, dy: 8).contains(frame))
            #expect(abs(frame.width / frame.height - size.width / size.height) < 0.05)
            #expect(abs(frame.midX - top.midX) <= 1)
            #expect(abs(frame.midY - top.midY) <= 1)
        }
        #expect(!sample.pictureFrame(for: .zero).isEmpty)
    }
}

/// The panel while a screenshot is dragged out of it. Nothing is dragged here: the
/// system's drag is replaced by a record of what it was asked for, and the tests say
/// when it began and how it ended. The panel is not put on screen.
@MainActor
@Suite struct ScreenshotPanelDragOutTests {
    private final class Session {
        let controller = ScreenshotPanelController()
        var reasons: [ScreenshotPanelController.CloseReason] = []
        var drags: [ScreenshotDragRequest] = []
        var log: [String] = []
        var time = Date(timeIntervalSinceReferenceDate: 5_000)
        var answer = samples(8)
        var canStart = true

        init() {
            controller.listensToTheSystem = false
            controller.putsThePanelOnScreen = false
            controller.onClose = { [unowned self] in reasons.append($0) }
            controller.startDrag = { [unowned self] request in
                drags.append(request)
                return canStart
            }
            controller.log = { [unowned self] in log.append($0) }
            controller.now = { [unowned self] in time }
            controller.model.environment.location = { (URL(fileURLWithPath: "/samples", isDirectory: true), nil) }
            controller.model.environment.find = { [unowned self] _, _ in answer }
            controller.model.environment.inBackground = { $0() }
            controller.model.environment.onMain = { $0() }
            controller.model.environment.edit = { _ in }
            controller.model.environment.open = { _ in }
            controller.model.environment.copy = { _ in }
            controller.model.environment.reveal = { _ in }
            controller.model.reload()
            controller.beginSession()
        }

        /// The button goes down on a screenshot and the pointer moves away with it held.
        func drag(_ index: Int) {
            controller.mouseWentDown(on: cell(answer[index]), at: CGPoint(x: 100, y: 400))
            controller.mouseMoved(to: CGPoint(x: 103, y: 400))
            controller.mouseMoved(to: CGPoint(x: 110, y: 405))
            controller.mouseMoved(to: CGPoint(x: 150, y: 300))
        }
    }

    @Test func aPressThatMovesStartsOneDragOfThatScreenshot() {
        let session = Session()
        session.drag(2)
        #expect(session.drags.map(\.screenshot) == [session.answer[2]])
        #expect(session.controller.dragState == .starting)
        // The dragged screenshot is the selection, as a file picked up in Finder is.
        #expect(session.controller.model.selection == 2)
        // The panel is still up: the system has not said that the drag is under way.
        #expect(session.controller.isOpen)
        #expect(!session.controller.isSetAside)
    }

    @Test func aClickAndADoubleClickStartNothing() {
        let session = Session()
        for _ in 0..<2 {
            session.controller.mouseWentDown(on: cell(session.answer[1]), at: CGPoint(x: 100, y: 400))
            session.controller.mouseMoved(to: CGPoint(x: 101, y: 401))
            session.controller.mouseCameUp()
        }
        session.controller.mouseMoved(to: CGPoint(x: 300, y: 300))
        #expect(session.drags.isEmpty)
        #expect(session.controller.dragState == .none)
        #expect(session.controller.isOpen)
        #expect(session.log.isEmpty)
    }

    @Test func aPressBesideTheScreenshotsStartsNothing() {
        let session = Session()
        session.controller.mouseWentDown(on: nil, at: CGPoint(x: 100, y: 20))
        session.controller.mouseMoved(to: CGPoint(x: 300, y: 300))
        #expect(session.drags.isEmpty)
    }

    /// As soon as the drag is under way the panel is gone, and it is not open: nothing
    /// that closes an open panel has anything left to close.
    @Test func thePanelIsSetAsideWhenTheDragIsUnderWay() {
        let session = Session()
        session.drag(2)
        session.controller.dragSessionBegan()
        #expect(session.controller.dragState == .underWay)
        #expect(!session.controller.isOpen)
        #expect(session.controller.isSetAside)
        #expect(session.reasons.isEmpty)

        // Taking the panel off the screen takes the keyboard from it. That is not a close.
        session.controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        session.controller.appCameForward(processIdentifier: 1)
        session.controller.close(.clickElsewhere)
        session.controller.loadingPatienceRanOut()
        #expect(session.reasons.isEmpty)
        #expect(session.controller.isSetAside)
    }

    /// Dropped where it was taken: the panel stays closed, as after Escape.
    @Test func aDropThatIsTakenLeavesThePanelClosed() {
        let session = Session()
        session.drag(2)
        session.controller.dragSessionBegan()
        session.time += 1.25
        session.controller.dragSessionEnded(operation: .copy)

        #expect(!session.controller.isOpen)
        #expect(!session.controller.isSetAside)
        #expect(session.controller.dragState == .none)
        #expect(session.reasons == [.dragEnded])
        #expect(session.log == ["drag began: 1 screenshot", "drag ended after 1250 ms: taken (copy)"])

        // Nothing brings it back afterwards.
        session.controller.dragSessionEnded(operation: [])
        session.controller.comeBack()
        #expect(!session.controller.isOpen)
        #expect(session.reasons == [.dragEnded])
    }

    /// Dropped where nothing took it, or cancelled: the panel is back as it was, open,
    /// with the dragged screenshot selected.
    @Test func aDragThatNothingTakesBringsThePanelBack() {
        let session = Session()
        session.controller.model.selection = 5
        session.drag(3)
        session.controller.dragSessionBegan()
        session.time += 0.4
        session.controller.dragSessionEnded(operation: [])

        #expect(session.controller.isOpen)
        #expect(!session.controller.isSetAside)
        #expect(session.controller.dragState == .none)
        #expect(session.reasons.isEmpty)
        #expect(session.controller.model.selection == 3)
        #expect(session.controller.model.state == .loaded)
        #expect(session.log == ["drag began: 1 screenshot", "drag ended after 400 ms: not taken"])

        // Back, it closes by the same rules as ever.
        session.controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(session.reasons == [.lostKeyboard])
    }

    /// A screenshot that landed while the panel was away is in the list when it is
    /// back, and the dragged one is still the selection.
    @Test func thePanelThatComesBackHasLookedAtTheFolderAgain() {
        let session = Session()
        session.drag(3)
        session.controller.dragSessionBegan()
        let dragged = session.answer[3]
        session.answer.insert(Screenshot(url: URL(fileURLWithPath: "/samples/New.png"), date: Date(timeIntervalSinceReferenceDate: 2_000)), at: 0)
        session.controller.dragSessionEnded(operation: [])

        #expect(session.controller.model.screenshots.count == 9)
        #expect(session.controller.model.selectedScreenshot == dragged)
    }

    /// A recording is dragged like a screenshot, and the log says which it was.
    @Test func theLogSaysWhatKindWasDraggedAndNeverItsName() {
        let session = Session()
        session.drag(4)
        session.controller.dragSessionBegan()
        session.controller.dragSessionEnded(operation: .generic)
        #expect(session.log == ["drag began: 1 recording", "drag ended after 0 ms: taken (generic)"])
        #expect(!session.log.contains { $0.contains("Sample") || $0.contains("/") })
    }

    /// The system saying twice that the drag is under way sets the panel aside once.
    @Test func beingToldTwiceThatTheDragBeganChangesNothing() {
        let session = Session()
        session.drag(2)
        session.controller.dragSessionBegan()
        session.time += 0.3
        session.controller.dragSessionBegan()
        session.controller.dragSessionEnded(operation: [])
        #expect(session.log == ["drag began: 1 screenshot", "drag ended after 300 ms: not taken"])
        #expect(session.controller.isOpen)
    }

    /// A second drag cannot start while one is on its way.
    @Test func oneDragAtATime() {
        let session = Session()
        session.drag(2)
        session.drag(5)
        #expect(session.drags.count == 1)
        #expect(session.controller.model.selection == 2)
    }

    /// If the system cannot start the drag, the panel stays as it is and the log says so.
    @Test func aDragThatCannotStartLeavesThePanelUp() {
        let session = Session()
        session.canStart = false
        session.drag(2)
        #expect(session.controller.dragState == .none)
        #expect(session.controller.isOpen)
        #expect(session.log == ["drag not started: nothing to start it from"])
        // The system saying anything about a drag now changes nothing.
        session.controller.dragSessionBegan()
        session.controller.dragSessionEnded(operation: [])
        #expect(session.controller.isOpen)
        #expect(session.reasons.isEmpty)
    }

    /// The panel closed for another reason before the system took the drag over. It is
    /// not set aside, and the end of the drag does not bring it back.
    @Test func aPanelThatClosedBeforeTheDragBeganStaysClosed() {
        let session = Session()
        session.drag(2)
        session.controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        session.controller.dragSessionBegan()
        #expect(!session.controller.isSetAside)
        session.controller.dragSessionEnded(operation: [])
        #expect(!session.controller.isOpen)
        #expect(session.reasons == [.lostKeyboard])
        #expect(session.log.last == "the panel was not waiting for this drag and stays as it is")
    }

    /// Opened again with its shortcut while the drag is still on its way: that panel is
    /// the user's, and neither end of the drag touches it.
    @Test func aPanelOpenedAgainDuringTheDragIsLeftAlone() {
        for operation in [NSDragOperation.copy, []] {
            let session = Session()
            session.drag(2)
            session.controller.dragSessionBegan()
            session.controller.toggle()
            #expect(session.controller.isOpen)
            #expect(!session.controller.isSetAside)

            session.controller.dragSessionEnded(operation: operation)
            #expect(session.controller.isOpen)
            #expect(session.reasons.isEmpty)
        }
    }

    /// After a drag, the next one works like the first.
    @Test func afterADragThatCameBackAnotherCanFollow() {
        let session = Session()
        session.drag(2)
        session.controller.dragSessionBegan()
        session.controller.dragSessionEnded(operation: [])
        session.drag(6)
        session.controller.dragSessionBegan()
        session.controller.dragSessionEnded(operation: .copy)
        #expect(session.drags.map(\.screenshot) == [session.answer[2], session.answer[6]])
        #expect(session.reasons == [.dragEnded])
        #expect(!session.controller.isOpen)
    }

    /// The panel's look at the mouse: the button down on a cell, a move with it held.
    /// The events are made here and handed over directly; none goes to the system.
    @Test func mouseEventsInThePanelBecomeADrag() throws {
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        let session = Session()
        session.controller.cellAt = { point in point.y > 100 ? cell(session.answer[1]) : nil }

        // A click.
        session.controller.handleMouse(try event(.leftMouseDown, 100, 400))
        session.controller.handleMouse(try event(.leftMouseUp, 100, 400))
        // A press in the footer that moves.
        session.controller.handleMouse(try event(.leftMouseDown, 100, 20))
        session.controller.handleMouse(try event(.leftMouseDragged, 200, 60))
        session.controller.handleMouse(try event(.leftMouseUp, 200, 60))
        // A click with ⌃ held, which opens the menu, and then moves.
        session.controller.handleMouse(try event(.leftMouseDown, 100, 400, .control))
        session.controller.handleMouse(try event(.leftMouseDragged, 130, 400, .control))
        session.controller.handleMouse(try event(.leftMouseUp, 130, 400))
        #expect(session.drags.isEmpty)

        // A press on a screenshot that moves.
        session.controller.handleMouse(try event(.leftMouseDown, 100, 400))
        session.controller.handleMouse(try event(.leftMouseDragged, 102, 400))
        #expect(session.drags.isEmpty)
        let moved = try event(.leftMouseDragged, 106, 400)
        session.controller.handleMouse(moved)
        #expect(session.drags.map(\.screenshot) == [session.answer[1]])
        // The drag starts from the event that made it one.
        #expect(session.drags.first?.event === moved)
    }

    /// While the folder is still being read there is nothing to drag.
    @Test func nothingIsDraggedBeforeTheListIsThere() throws {
        let controller = ScreenshotPanelController()
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        var asked = 0
        controller.startDrag = { _ in asked += 1; return true }
        controller.log = { _ in }
        controller.cellAt = { _ in cell(samples(1)[0]) }
        controller.beginSession()
        #expect(controller.model.state == .loading)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 100, y: 400), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        controller.handleMouse(down)
        controller.mouseMoved(to: CGPoint(x: 200, y: 200))
        #expect(asked == 0)
    }
}

/// Setting a panel aside, for any panel of this kind.
@MainActor
@Suite struct PanelSetAsideTests {
    private func panel() -> (KeyboardPanelController, () -> [KeyboardPanelController.CloseReason]) {
        let controller = KeyboardPanelController(name: "test panel")
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        var reasons: [KeyboardPanelController.CloseReason] = []
        controller.onClose = { reasons.append($0) }
        return (controller, { reasons })
    }

    @Test func aPanelSetAsideIsNotOpen() {
        let (controller, reasons) = panel()
        controller.beginSession()
        controller.setAside()
        #expect(!controller.isOpen)
        #expect(controller.isSetAside)
        #expect(reasons().isEmpty)
    }

    @Test func onlyAnOpenPanelCanBeSetAside() {
        let (controller, _) = panel()
        controller.setAside()
        #expect(!controller.isSetAside)
        controller.beginSession()
        controller.close(.command)
        controller.setAside()
        #expect(!controller.isSetAside)
    }

    @Test func itComesBackOpenOrStaysAwayClosed() {
        let (back, backReasons) = panel()
        back.beginSession()
        back.setAside()
        back.comeBack()
        #expect(back.isOpen)
        #expect(!back.isSetAside)
        #expect(backReasons().isEmpty)

        let (away, awayReasons) = panel()
        away.beginSession()
        away.setAside()
        away.stayAway(.dragEnded)
        #expect(!away.isOpen)
        #expect(!away.isSetAside)
        #expect(awayReasons() == [.dragEnded])
        // Once.
        away.stayAway(.dragEnded)
        away.comeBack()
        #expect(!away.isOpen)
        #expect(awayReasons() == [.dragEnded])
    }

    /// A panel that was never set aside, or is open again, is not touched by either.
    @Test func comingBackAndStayingAwayNeedAPanelSetAside() {
        let (controller, reasons) = panel()
        controller.comeBack()
        controller.stayAway(.dragEnded)
        #expect(!controller.isOpen)

        controller.beginSession()
        controller.setAside()
        controller.toggle()
        #expect(controller.isOpen)
        #expect(!controller.isSetAside)
        controller.stayAway(.dragEnded)
        #expect(controller.isOpen)
        #expect(reasons().isEmpty)
    }

    /// The panel is built with its controller's look at the mouse in place.
    @Test func thePanelIsBuiltToSeeTheMouse() {
        let panel = ScreenshotPanelController().makePanel()
        #expect(panel.onMouse != nil)
    }
}
