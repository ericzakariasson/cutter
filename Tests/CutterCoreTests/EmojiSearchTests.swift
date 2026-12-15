import Foundation
import Testing

@testable import CutterCore

@Suite struct EmojiCatalogAndSearchTests {
    @Test func bundledCatalogLoadsFullUnicode16BaseSet() {
        let items = EmojiCatalog.loadBundled()
        #expect(items.count >= 1800)
        #expect(items.contains { $0.char == "🚀" && $0.name == "rocket" })
        #expect(items.contains { $0.char == "🎉" && $0.shortcodes.contains("tada") })
        #expect(items.contains { $0.char == "👍" && $0.supportsSkinTone })
        #expect(items.contains { $0.char == "🚀" && !$0.supportsSkinTone })
    }

    @Test func skinToneAppliesCleanlyToSimpleVariationSelectorAndZWJEmojis() {
        let thumbsUp = EmojiItem(char: "👍", name: "thumbs up", category: .people, supportsSkinTone: true)
        let victory = EmojiItem(char: "✌️", name: "victory hand", category: .people, supportsSkinTone: true)
        let coder = EmojiItem(char: "🧑‍💻", name: "technologist", category: .people, supportsSkinTone: true)
        let rocket = EmojiItem(char: "🚀", name: "rocket", category: .travel, supportsSkinTone: false)

        #expect(EmojiSkinTone.default.apply(to: thumbsUp) == "👍")
        #expect(EmojiSkinTone.medium.apply(to: thumbsUp) == "👍🏽")
        #expect(EmojiSkinTone.light.apply(to: victory) == "✌🏻")
        #expect(EmojiSkinTone.dark.apply(to: coder) == "🧑🏿‍💻")
        #expect(EmojiSkinTone.medium.apply(to: rocket) == "🚀")
        #expect(EmojiSkinTone.dark.next == .default)
    }

    @Test func recentsStoreDeduplicatesCapsAndPersistsSkinTone() {
        let storage = InMemoryEmojiStorage()
        let store = EmojiRecentsStore(storage: storage, maxRecents: 3)

        #expect(store.loadRecents().isEmpty)
        #expect(store.loadSkinTone() == .default)

        store.recordUsage(of: "🚀")
        store.recordUsage(of: "🎉")
        store.recordUsage(of: "🔥")
        store.recordUsage(of: "🚀")
        #expect(store.loadRecents() == ["🚀", "🔥", "🎉"])

        store.recordUsage(of: "☕")
        #expect(store.loadRecents() == ["☕", "🚀", "🔥"])

        store.saveSkinTone(.mediumLight)
        #expect(store.loadSkinTone() == .mediumLight)
    }

    @Test func hybridSearchMatchesShortcodesVibesTyposAndCompounds() {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)

        let celebrate = engine.search("celebrate", limit: 5).map(\.item.char)
        #expect(celebrate.prefix(3).contains("🎉"))
        #expect(celebrate.prefix(4).contains("🥳"))

        let shipIt = engine.search("ship it", limit: 5).map(\.item.char)
        #expect(shipIt.first == "🚀" || shipIt.prefix(3).contains("🚀"))
        #expect(shipIt.prefix(4).contains("🚢"))

        let caffeine = engine.search("caffeine", limit: 5).map(\.item.char)
        #expect(caffeine.first == "☕")

        let typo = engine.search("caffiene", limit: 5).map(\.item.char)
        #expect(typo.prefix(3).contains("☕"))

        let shortcode = engine.search(":tada:", limit: 5).map(\.item.char)
        #expect(shortcode.first == "🎉")

        let compound = engine.search("brokenhearted", limit: 5).map(\.item.char)
        #expect(compound.prefix(3).contains("💔"))

        let bugFix = engine.search("fixing a bug", limit: 6).map(\.item.char)
        #expect(bugFix.contains("🐛") || bugFix.contains("🔧") || bugFix.contains("🛠️"))

        let approved = engine.search("approved", limit: 6).map(\.item.char)
        #expect(approved.contains("✅"))
        #expect(approved.contains("👍"))
    }

    @Test func semanticScoresLiftMatchesWithoutLexicalOverlap() {
        let items = [
            EmojiItem(char: "🎯", name: "bullseye", category: .activities, keywords: ["target"]),
            EmojiItem(char: "🧠", name: "brain", category: .people, keywords: ["smart"]),
            EmojiItem(char: "🍕", name: "pizza", category: .food, keywords: ["cheese"]),
        ]
        let engine = EmojiSearchEngine(items: items)

        let matches = engine.search("cognition", limit: 3) { _, _ in
            [0.05, 0.72, 0.02]
        }
        #expect(matches.map(\.item.char) == ["🧠"])
    }

    @Test func emojiBarActionDefaultsToCommandShiftEAndNeedsNoAccessibility() throws {
        let configuration = ShortcutConfiguration()
        let commandShiftE = KeyCombo(keyCode: KeyCode.e, modifiers: [.command, .shift])
        #expect(WindowAction.emojiBar.title == "Emoji Search")
        #expect(WindowAction.emojiBar.rawValue == "emojiBar")
        #expect(WindowAction.emojiBar.behavior == .toggleEmojiBar)
        #expect(!WindowAction.emojiBar.needsAccessibility)
        #expect(!WindowAction.emojiBar.movesBetweenDisplays)
        #expect(configuration.shortcut(for: .emojiBar) == commandShiftE)
        #expect(configuration.action(for: commandShiftE) == .emojiBar)

        // Keeping Show Emoji & Symbols on Control-Command-E alongside Emoji Search
        let controlCommandE = KeyCombo(keyCode: KeyCode.e, modifiers: [.control, .command])
        #expect(configuration.shortcut(for: .emojiAndSymbols) == controlCommandE)

        // A user who already mapped Cmd+Shift+E elsewhere keeps it there
        let json = #"{"topLeft":{"combo":{"keyCode":14,"modifiers":12}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .topLeft) == commandShiftE)
        #expect(decoded.shortcut(for: .emojiBar) == nil)
    }
}
