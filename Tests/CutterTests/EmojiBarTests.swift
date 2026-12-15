import AppKit
import CutterCore
import Foundation
import Testing

@testable import Cutter

private func emojiKeyEvent(
    _ keyCode: UInt16,
    characters: String = "",
    modifiers: NSEvent.ModifierFlags = []
) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    )!
}

@MainActor
@Suite struct EmojiBarTests {
    private func makeModel(
        canPaste: Bool = true,
        semanticScorer: EmojiSearchEngine.SemanticScorer? = nil
    ) -> (
        model: EmojiBarModel,
        inserted: () -> [String],
        copied: () -> [String],
        closed: () -> Int
    ) {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)
        let store = EmojiRecentsStore(storage: InMemoryEmojiStorage())

        var insertedList: [String] = []
        var copiedList: [String] = []
        var closeCount = 0

        var env = EmojiBarModel.Environment()
        env.close = { closeCount += 1 }
        env.insertEmoji = { insertedList.append($0) }
        env.copyEmoji = { copiedList.append($0) }
        env.canPaste = { canPaste }

        let model = EmojiBarModel(engine: engine, store: store, semanticScorer: semanticScorer, environment: env)
        return (model, { insertedList }, { copiedList }, { closeCount })
    }

    @Test func typingFiltersLiveAndEscapeClearsBeforeClosing() {
        let (model, _, _, closed) = makeModel()
        model.prepare()
        #expect(!model.isSearching)
        #expect(model.visible.count == 54)

        model.perform(.type("mind blown"))
        #expect(model.query == "mind blown")
        #expect(model.visible.first?.char == "🤯")
        #expect(model.visible.count < 12)

        // Nonsense query narrows all the way to empty state
        model.perform(.selectAll)
        model.perform(.type("zxcvbnm"))
        #expect(model.visible.isEmpty)

        // First Escape clears the query
        model.perform(.escape)
        #expect(model.query.isEmpty)
        #expect(!model.visible.isEmpty)
        #expect(closed() == 0)

        // Second Escape closes the bar
        model.perform(.escape)
        #expect(closed() == 1)
    }

    @Test func returnInsertsAndOptionReturnOrCmdCCopies() {
        let (model, inserted, copied, closed) = makeModel()
        model.prepare()
        model.perform(.type("ship it"))
        let first = model.visible[0].char

        model.perform(.insertSelected)
        #expect(inserted() == [first])
        #expect(closed() == 1)
        #expect(model.recents.first == first)

        model.perform(.copySelected)
        #expect(copied() == [first])
        #expect(closed() == 2)
    }

    @Test func skinToneButtonCyclesAndAppliesToInsertedEmoji() {
        let (model, inserted, _, closed) = makeModel()
        model.prepare()
        model.perform(.type("thumbs up"))
        #expect(model.visible.first?.char == "👍")

        model.cycleSkinTone()
        #expect(model.skinTone == .light)
        model.perform(.insertSelected)
        #expect(inserted() == ["👍🏻"])
        #expect(closed() == 1)
        // Recents store base char so skin tone remains dynamic
        #expect(model.recents.first == "👍")
    }

    @Test func keyEventsMapOnlyToSimpleExpectedCommands() {
        let (model, _, _, _) = makeModel()
        model.prepare()

        #expect(model.command(for: emojiKeyEvent(KeyCode.escape)) == .escape)
        #expect(model.command(for: emojiKeyEvent(KeyCode.returnKey)) == .insertSelected)
        #expect(model.command(for: emojiKeyEvent(KeyCode.returnKey, modifiers: [.option])) == .copySelected)
        #expect(model.command(for: emojiKeyEvent(8, characters: "c", modifiers: [.command])) == .copySelected)
        #expect(model.command(for: emojiKeyEvent(0, characters: "a", modifiers: [.command])) == .selectAll)
        #expect(model.command(for: emojiKeyEvent(13, characters: "w", modifiers: [.command])) == .close)
        #expect(model.command(for: emojiKeyEvent(KeyCode.tab)) == .nextCategory)
        #expect(model.command(for: emojiKeyEvent(KeyCode.tab, modifiers: [.shift])) == .previousCategory)
        #expect(model.command(for: emojiKeyEvent(KeyCode.space, characters: " ")) == nil)

        // Extra bar shortcuts removed: Cmd+E, Cmd+T, Cmd+1..9 are no-ops
        #expect(model.command(for: emojiKeyEvent(14, characters: "e", modifiers: [.command])) == nil)
        #expect(model.command(for: emojiKeyEvent(17, characters: "t", modifiers: [.command])) == nil)
        #expect(model.command(for: emojiKeyEvent(18, characters: "1", modifiers: [.command])) == nil)

        model.perform(.type("ship"))
        #expect(model.command(for: emojiKeyEvent(KeyCode.space, characters: " ")) == .type(" "))
    }

    @Test func keyPanelRoutesTypedCharactersImmediatelyIntoLiveFilter() {
        let store = EmojiRecentsStore(storage: InMemoryEmojiStorage())
        let controller = EmojiBarController(store: store)
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false

        let panel = controller.makePanel()
        panel.holdsKeyboardOverride = true
        controller.open()
        #expect(controller.isOpen)

        for ch in ["r", "o", "c", "k", "e", "t"] {
            panel.sendEvent(emojiKeyEvent(0, characters: ch))
        }
        #expect(controller.model.query == "rocket")
        #expect(controller.model.visible.first?.char == "🚀")
        #expect(controller.model.visible.count <= 6)

        panel.sendEvent(emojiKeyEvent(KeyCode.delete))
        #expect(controller.model.query == "rocke")

        panel.sendEvent(emojiKeyEvent(KeyCode.escape))
        #expect(controller.model.query.isEmpty)
        #expect(controller.isOpen)

        panel.sendEvent(emojiKeyEvent(KeyCode.escape))
        #expect(!controller.isOpen)
    }

    @Test func inserterWritesTransientPasteboardAndRestoresWhenAllowed() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("original clipboard value", forType: .string)

        var pasted = 0
        var delayed: [(TimeInterval, () -> Void)] = []
        var notedCounts: [Int] = []

        var env = EmojiInserter.Environment()
        env.pasteboard = pasteboard
        env.canPaste = { true }
        env.clipboardAccess = { _ in .allowed }
        env.pasteIntoFrontApp = { pasted += 1 }
        env.noteInternalClipboardChange = { notedCounts.append($0) }
        env.after = { delay, work in delayed.append((delay, work)) }
        env.log = { _ in }

        let inserter = EmojiInserter(environment: env)
        inserter.insert("🚀")

        #expect(pasteboard.string(forType: .string) == "🚀")
        let types = (pasteboard.pasteboardItems?.first?.types ?? []).map(\.rawValue)
        #expect(ClipboardRules.mark(in: types) == .transient)
        #expect(notedCounts.count == 1)

        #expect(delayed.count == 1)
        delayed.removeFirst().1()
        #expect(pasted == 1)

        #expect(delayed.count == 1)
        delayed.removeFirst().1()
        #expect(pasteboard.string(forType: .string) == "original clipboard value")
        #expect(notedCounts.count == 2)
    }

    @Test func inserterSkipsPreReadWhenClipboardAccessIsNotAllowed() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("do not prompt", forType: .string)

        var pasted = 0
        var delayed: [(TimeInterval, () -> Void)] = []

        var env = EmojiInserter.Environment()
        env.pasteboard = pasteboard
        env.canPaste = { true }
        env.clipboardAccess = { _ in .asks(listed: false) }
        env.pasteIntoFrontApp = { pasted += 1 }
        env.after = { delay, work in delayed.append((delay, work)) }
        env.log = { _ in }

        let inserter = EmojiInserter(environment: env)
        inserter.insert("🎉")

        #expect(pasteboard.string(forType: .string) == "🎉")
        #expect(delayed.count == 1)
        delayed.removeFirst().1()
        #expect(pasted == 1)
        #expect(delayed.isEmpty)
    }

    @Test func semanticIndexReturnsTightFilteredMatchesForSemanticQueries() {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)
        let semanticIndex = EmojiSemanticIndex()
        let built = semanticIndex.buildSynchronously(items: items)
        #expect(built)

        let scorer: EmojiSearchEngine.SemanticScorer = { q, tokens in
            semanticIndex.score(query: q, activeTokens: tokens)
        }

        let mindBlown = engine.search("mind blown", limit: 36, semanticScorer: scorer).map(\.item.char)
        #expect(mindBlown.first == "🤯")
        #expect(mindBlown.count <= 12)

        let shipIt = engine.search("ship it", limit: 36, semanticScorer: scorer).map(\.item.char)
        #expect(shipIt.first == "🚀")
        #expect(shipIt.count <= 15)

        let fixingBug = engine.search("fixing a bug", limit: 36, semanticScorer: scorer).map(\.item.char)
        #expect(fixingBug.contains("🐛") || fixingBug.contains("🔧") || fixingBug.contains("🛠️"))
        #expect(fixingBug.count <= 18)

        let caffeine = engine.search("caffeine", limit: 36, semanticScorer: scorer).map(\.item.char)
        #expect(caffeine.first == "☕")
        #expect(caffeine.count <= 12)

        let celebratory = engine.search("celebratory", limit: 36, semanticScorer: scorer).map(\.item.char)
        #expect(celebratory.contains("🥳") || celebratory.contains("🎉") || celebratory.contains("🥂"))
        #expect(celebratory.count <= 12)

        #expect(engine.search("zxcvbnmqwerty", limit: 36, semanticScorer: scorer).isEmpty)
    }
}
