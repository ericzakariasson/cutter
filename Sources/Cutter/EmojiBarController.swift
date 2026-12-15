import AppKit
import CutterCore
import SwiftUI

/// Shows and hides Cutter's custom semantic emoji search bar, positioned centered in the
/// upper-middle of the active display (the display under the mouse pointer).
final class EmojiBarController: KeyboardPanelController {
    let model: EmojiBarModel
    let semanticIndex: EmojiSemanticIndex
    let inserter: EmojiInserter

    /// Replaceable in tests to choose the active pointer location without reading the live mouse.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    var availableScreens: () -> [NSScreen] = { NSScreen.screens }

    init(
        items: [EmojiItem] = EmojiCatalog.loadBundled(),
        store: EmojiRecentsStore = EmojiRecentsStore(),
        semanticIndex: EmojiSemanticIndex = EmojiSemanticIndex(),
        inserter: EmojiInserter = EmojiInserter(),
        onOpenSystemPicker: @escaping () -> Void = {}
    ) {
        self.semanticIndex = semanticIndex
        self.inserter = inserter

        let engine = EmojiSearchEngine(items: items)
        var environment = EmojiBarModel.Environment()
        environment.insertEmoji = { [inserter] emoji in
            inserter.insert(emoji)
        }
        environment.copyEmoji = { [inserter] emoji in
            inserter.copy(emoji)
        }
        environment.openSystemPicker = {
            DispatchQueue.main.async(execute: onOpenSystemPicker)
        }

        self.model = EmojiBarModel(
            engine: engine,
            store: store,
            semanticScorer: { [weak semanticIndex] query, tokens in
                semanticIndex?.score(query: query, activeTokens: tokens)
            },
            environment: environment
        )

        super.init(name: "emoji bar")

        model.environment.close = { [weak self] in
            self?.close(.command)
        }
    }

    /// Warms up the on-device `NLEmbedding` index off the main thread so the first search is instant.
    func prewarm() {
        semanticIndex.prewarm(items: model.engine.items) { [weak self] in
            self?.model.refreshSearchIfActive()
        }
    }

    override func open() {
        if !semanticIndex.isReady {
            prewarm()
        }
        model.prepare()
        present()
    }

    override func sessionDidEnd() {
        model.panelClosed()
    }

    override func targetScreen() -> NSScreen? {
        let point = pointerLocation()
        if let underPointer = availableScreens().first(where: { NSMouseInRect(point, $0.frame, false) }) {
            return underPointer
        }
        return super.targetScreen()
    }

    override func makeContent() -> (view: NSView, size: CGSize) {
        let hosting = NSHostingView(rootView: EmojiBarView(model: model))
        return (hosting, EmojiBarView.size)
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard let command = model.command(for: event) else {
            return false
        }
        model.perform(command)
        return true
    }
}
