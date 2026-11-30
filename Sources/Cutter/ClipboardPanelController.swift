import AppKit
import CutterCore
import SwiftUI

/// Shows and hides the clipboard-history panel, and pastes from it.
///
/// The panel follows the rules of `KeyboardPanelController`: it holds the keyboard
/// while it is open and lets go at the first sign that the user is elsewhere.
///
/// Pasting happens after the panel has closed. While the panel is up it has the
/// keyboard and the app in front does not; that app can take a paste only once it has
/// the keyboard again, which is a moment after the panel has gone.
final class ClipboardPanelController: KeyboardPanelController {
    /// How long after closing the paste is sent: time for the app in front to have the
    /// keyboard again.
    static let pasteDelay: TimeInterval = 0.15

    let model: ClipboardPanelModel
    let paster: ClipboardPaster
    var after: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private let thumbnails = ClipboardThumbnails()
    private let details = ClipboardRowDetails()
    private let opened = OpenedAt()

    init(recorder: ClipboardRecorder, paster: ClipboardPaster = ClipboardPaster()) {
        model = ClipboardPanelModel(recorder: recorder)
        self.paster = paster
        super.init(name: "clipboard panel")
        model.environment.close = { [weak self] in
            self?.close(.command)
        }
        model.environment.pasteIntoFrontApp = { [weak self] in
            self?.pasteWhenTheKeyboardIsBack()
        }
    }

    override func open() {
        model.prepare()
        opened.date = Date()
        // How many, never what.
        model.recorder.environment.log("panel opening with \(model.entries.count) in the history")
        present()
    }

    func pasteWhenTheKeyboardIsBack() {
        after(Self.pasteDelay) { [paster] in
            paster.paste()
        }
    }

    override func makeContent() -> (view: NSView, size: CGSize) {
        (NSHostingView(rootView: ClipboardPanelContent(model: model, thumbnails: thumbnails, details: details, opened: opened)), ClipboardHistoryView.size)
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard let command = ClipboardPanelModel.command(for: event) else {
            return false
        }
        model.perform(command)
        return true
    }
}

/// When the panel was last opened, from which its rows count their ages.
final class OpenedAt: ObservableObject {
    @Published var date = Date()
}

private struct ClipboardPanelContent: View {
    @ObservedObject var model: ClipboardPanelModel
    let thumbnails: ClipboardThumbnails
    let details: ClipboardRowDetails
    @ObservedObject var opened: OpenedAt

    var body: some View {
        ClipboardHistoryView(model: model, thumbnails: thumbnails, details: details, now: opened.date)
    }
}
