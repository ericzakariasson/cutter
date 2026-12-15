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
        closed: () -> Int,
        openedSystem: () -> Int
    ) {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)
        let store = EmojiRecentsStore(storage: InMemoryEmojiStorage())

        var insertedList: [String] = []
        var copiedList: [String] = []
        var closeCount = 0
        var systemPickerCount = 0

        var env = EmojiBarModel.Environment()
        env.close = { closeCount += 1 }
        env.insertEmoji = { insertedList.append($0) }
        env.copyEmoji = { copiedList.append($0) }
        env.openSystemPicker = { systemPickerCount += 1 }
        env.canPaste = { canPaste }

        let model = EmojiBarModel(engine: engine, store: store, semanticScorer: semanticScorer, environment: env)
        return (model, { insertedList }, { copiedList }, { closeCount }, { systemPickerCount })
    }

    @Test func typingSearchesAndEscapeClearsBeforeClosing() {
        let (model, _, _, closed, _) = makeModel()
        model.prepare()
        #expect(!model.isSearching)
        #expect(!model.visible.isEmpty)

        model.perform(.type("mind blown"))
        #expect(model.query == "mind blown")
        #expect(model.visible.first?.char == "🤯")

        // First Escape clears the query
        model.perform(.escape)
        #expect(model.query.isEmpty)
        #expect(closed() == 0)

        // Second Escape closes the bar
        model.perform(.escape)
        #expect(closed() == 1)
    }

    @Test func returnInsertsOptionReturnCopiesAndCmd1Through9QuickPick() {
        let (model, inserted, copied, closed, _) = makeModel()
        model.prepare()
        model.perform(.type("ship it"))
        let first = model.visible[0].char
        let second = model.visible[1].char

        model.perform(.insertSelected)
        #expect(inserted() == [first])
        #expect(closed() == 1)
        #expect(model.recents.first == first)

        model.perform(.copySelected)
        #expect(copied() == [first])
        #expect(closed() == 2)

        model.perform(.insertAt(2))
        #expect(inserted().last == second)
        #expect(model.recents.first == second)
    }

    @Test func skinToneAppliesToInsertedEmojiAndCmdEOpensSystemPicker() {
        let (model, inserted, _, closed, openedSystem) = makeModel()
        model.prepare()
        model.perform(.type("thumbs up"))
        #expect(model.visible.first?.char == "👍")

        model.perform(.cycleSkinTone)
        #expect(model.skinTone == .light)
        model.perform(.insertSelected)
        #expect(inserted() == ["👍🏻"])
        // Recents store base char so skin tone remains dynamic
        #expect(model.recents.first == "👍")

        model.perform(.openSystemPicker)
        #expect(openedSystem() == 1)
        #expect(closed() == 2)
    }

    @Test func keyEventsMapToExpectedCommands() {
        let (model, _, _, _, _) = makeModel()
        model.prepare()

        #expect(model.command(for: emojiKeyEvent(KeyCode.escape)) == .escape)
        #expect(model.command(for: emojiKeyEvent(KeyCode.returnKey)) == .insertSelected)
        #expect(model.command(for: emojiKeyEvent(KeyCode.returnKey, modifiers: [.option])) == .copySelected)
        #expect(model.command(for: emojiKeyEvent(14, characters: "e", modifiers: [.command])) == .openSystemPicker)
        #expect(model.command(for: emojiKeyEvent(17, characters: "t", modifiers: [.command])) == .cycleSkinTone)
        #expect(model.command(for: emojiKeyEvent(18, characters: "1", modifiers: [.command])) == .insertAt(1))
        #expect(model.command(for: emojiKeyEvent(0, characters: "a", modifiers: [.command])) == .selectAll)
        #expect(model.command(for: emojiKeyEvent(KeyCode.tab)) == .nextCategory)
        #expect(model.command(for: emojiKeyEvent(KeyCode.tab, modifiers: [.shift])) == .previousCategory)
        #expect(model.command(for: emojiKeyEvent(KeyCode.space, characters: " ")) == nil)

        model.perform(.type("ship"))
        #expect(model.command(for: emojiKeyEvent(KeyCode.space, characters: " ")) == .type(" "))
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

        // Immediately holds emoji with transient + auto-generated markers
        #expect(pasteboard.string(forType: .string) == "🚀")
        let types = (pasteboard.pasteboardItems?.first?.types ?? []).map(\.rawValue)
        #expect(ClipboardRules.mark(in: types) == .transient)
        #expect(notedCounts.count == 1)

        // Fire paste delay
        #expect(delayed.count == 1)
        delayed.removeFirst().1()
        #expect(pasted == 1)

        // Fire restore delay -> original clipboard restored cleanly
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
        // No restore scheduled because snapshot was skipped
        #expect(delayed.isEmpty)
    }

    @Test func semanticIndexReturnsRelevantMatchesForSemanticQueries() {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)
        let semanticIndex = EmojiSemanticIndex()
        let built = semanticIndex.buildSynchronously(items: items)
        #expect(built)

        let scorer: EmojiSearchEngine.SemanticScorer = { q, tokens in
            semanticIndex.score(query: q, activeTokens: tokens)
        }

        let mindBlown = engine.search("mind blown", limit: 5, semanticScorer: scorer).map(\.item.char)
        #expect(mindBlown.first == "🤯")

        let shipIt = engine.search("ship it", limit: 5, semanticScorer: scorer).map(\.item.char)
        #expect(shipIt.prefix(3).contains("🚀"))

        let fixingBug = engine.search("fixing a bug", limit: 6, semanticScorer: scorer).map(\.item.char)
        #expect(fixingBug.contains("🐛") || fixingBug.contains("🔧") || fixingBug.contains("🛠️"))

        let caffeine = engine.search("caffeine", limit: 5, semanticScorer: scorer).map(\.item.char)
        #expect(caffeine.first == "☕")

        // Unseen query with no direct keyword in CLDR or vibes
        let celebratory = engine.search("celebratory", limit: 8, semanticScorer: scorer).map(\.item.char)
        #expect(celebratory.contains("🥳") || celebratory.contains("🎉") || celebratory.contains("🥂"))
    }
}
