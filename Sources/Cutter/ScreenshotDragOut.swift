import AppKit
import CutterCore
import SwiftUI

/// Tells AppKit where a screenshot's cell is in the panel. The view is empty and takes
/// no click: it is there to be found, by `ScreenshotCells.cell(at:in:)`.
struct ScreenshotCellMarker: NSViewRepresentable {
    let screenshot: Screenshot

    func makeNSView(context: Context) -> ScreenshotCellMarkerView {
        let view = ScreenshotCellMarkerView()
        view.screenshot = screenshot
        return view
    }

    func updateNSView(_ view: ScreenshotCellMarkerView, context: Context) {
        view.screenshot = screenshot
    }
}

final class ScreenshotCellMarkerView: NSView {
    var screenshot: Screenshot?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Which screenshot's cell is at a point of the panel's window.
enum ScreenshotCells {
    struct Cell {
        let screenshot: Screenshot
        /// The whole cell, in the window's coordinates, also the part scrolled out of sight.
        let frame: CGRect
    }

    /// Only the part of a cell that can be seen counts: a cell scrolled under the
    /// panel's header or footer is not there to be pressed.
    static func cell(at point: CGPoint, in root: NSView) -> Cell? {
        for marker in markers(in: root) {
            // A view's visible rectangle can reach beyond its bounds, since views no
            // longer clip to them: it is what the scroll view lets through.
            let seen = marker.bounds.intersection(marker.visibleRect)
            guard let screenshot = marker.screenshot, !seen.isEmpty else {
                continue
            }
            if marker.convert(seen, to: nil).contains(point) {
                return Cell(screenshot: screenshot, frame: marker.convert(marker.bounds, to: nil))
            }
        }
        return nil
    }

    static func markers(in view: NSView) -> [ScreenshotCellMarkerView] {
        var found: [ScreenshotCellMarkerView] = []
        if let marker = view as? ScreenshotCellMarkerView {
            found.append(marker)
        }
        for subview in view.subviews {
            found.append(contentsOf: markers(in: subview))
        }
        return found
    }
}

/// Tells a press that becomes a drag from one that stays a click.
///
/// The button goes down on a cell; once the pointer has moved a few points from there
/// with the button held, that is a drag of the cell, once. A click, a double click, or
/// a press that began beside the cells never is.
struct DragOutTracker {
    /// How far the pointer moves before a press is a drag.
    static let slop: CGFloat = 4

    private var press: (cell: ScreenshotCells.Cell, at: CGPoint)?

    /// The button went down, on this cell or on none.
    mutating func pressed(on cell: ScreenshotCells.Cell?, at point: CGPoint) {
        press = cell.map { ($0, point) }
    }

    /// The pointer moved with the button held. Returns the cell when this is the move
    /// that makes the press a drag.
    mutating func moved(to point: CGPoint) -> ScreenshotCells.Cell? {
        guard let press, hypot(point.x - press.at.x, point.y - press.at.y) >= Self.slop else {
            return nil
        }
        self.press = nil
        return press.cell
    }

    mutating func released() {
        press = nil
    }
}

/// What a drag of a screenshot out of the panel is started with.
struct ScreenshotDragRequest {
    let screenshot: Screenshot
    /// The picture that follows the pointer, and where it starts, in the window's
    /// coordinates: the thumbnail, lifted off its cell.
    let image: NSImage
    let frame: CGRect
    /// The mouse event the drag starts from, and the view it starts in. Tests have neither.
    let event: NSEvent?
    let view: NSView?
}

/// The AppKit side of dragging a screenshot out: what is offered, and hearing how it ends.
///
/// The drag carries the file itself, as a file URL, which is what Finder puts on a drag
/// and what apps that take files expect. It is offered for copying only: nothing that
/// takes the drop can move the screenshot away from where macOS saved it.
final class ScreenshotDragSource: NSObject, NSDraggingSource {
    /// The drag is under way: the system has taken it over.
    var onBegan: () -> Void = {}
    /// The drag is over. The operation is what the place it was dropped on did with it;
    /// none when nothing took it or the drag was cancelled.
    var onEnded: (NSDragOperation) -> Void = { _ in }

    /// Starts the drag. Returns false when there is nothing to start it from.
    @discardableResult
    func begin(_ request: ScreenshotDragRequest) -> Bool {
        guard let event = request.event, let view = request.view, view.window != nil else {
            return false
        }
        let item = NSDraggingItem(pasteboardWriter: request.screenshot.url as NSURL)
        item.setDraggingFrame(view.convert(request.frame, from: nil), contents: request.image)
        let session = view.beginDraggingSession(with: [item], event: event, source: self)
        // A drag that nothing takes ends where it is let go: the picture does not fly
        // back to a panel that is not there.
        session.animatesToStartingPositionsOnCancelOrFail = false
        return true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.operations(for: context)
    }

    /// Other apps may copy. Nothing of Cutter's own takes a screenshot.
    static func operations(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    /// ⌘ or ⌥ held during the drag does not turn the copy into something not offered.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        onBegan()
    }

    /// A drag that moves is under way too, should the system not have said that it began.
    /// Saying it again changes nothing.
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        onBegan()
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onEnded(operation)
    }

    /// The operation in a word, for the log.
    static func name(of operation: NSDragOperation) -> String {
        if operation.isEmpty { return "none" }
        if operation.contains(.copy) { return "copy" }
        if operation.contains(.move) { return "move" }
        if operation.contains(.link) { return "link" }
        if operation.contains(.generic) { return "generic" }
        if operation.contains(.delete) { return "delete" }
        return "other"
    }
}

extension ScreenshotCells.Cell {
    /// Where the thumbnail sits in the cell, in the window's coordinates: fitted into
    /// the picture's part of the cell, which is the top of it, above the date.
    func pictureFrame(for imageSize: CGSize) -> CGRect {
        let inset: CGFloat = 9
        let area = CGRect(
            x: frame.minX + inset,
            y: frame.maxY - ScreenshotBrowserView.cellHeight + inset,
            width: ScreenshotBrowserView.cellWidth - 2 * inset,
            height: ScreenshotBrowserView.cellHeight - 2 * inset
        )
        guard imageSize.width > 0, imageSize.height > 0 else {
            return area
        }
        let scale = min(area.width / imageSize.width, area.height / imageSize.height)
        let size = CGSize(width: (imageSize.width * scale).rounded(), height: (imageSize.height * scale).rounded())
        return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }
}
