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

    @Test func hybridSearchMatchesShortcodesVibesTyposCompoundsAndFiltersTightly() {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)

        let celebrate = engine.search("celebrate", limit: 36).map(\.item.char)
        #expect(celebrate.prefix(3).contains("🎉"))
        #expect(celebrate.prefix(4).contains("🥳"))

        let shipIt = engine.search("ship it", limit: 36).map(\.item.char)
        #expect(shipIt.first == "🚀")
        #expect(shipIt.prefix(4).contains("🚢"))
        #expect(shipIt.prefix(4).contains("📦"))
        #expect(shipIt.count <= 15)

        let caffeine = engine.search("caffeine", limit: 36).map(\.item.char)
        #expect(caffeine.first == "☕")
        #expect(caffeine.count <= 12)

        let typo = engine.search("caffiene", limit: 36).map(\.item.char)
        #expect(typo.prefix(3).contains("☕"))

        let shortcode = engine.search(":tada:", limit: 36).map(\.item.char)
        #expect(shortcode.first == "🎉")

        let compound = engine.search("brokenhearted", limit: 36).map(\.item.char)
        #expect(compound.prefix(3).contains("💔"))

        let bugFix = engine.search("fixing a bug", limit: 36).map(\.item.char)
        #expect(bugFix.contains("🐛") || bugFix.contains("🔧") || bugFix.contains("🛠️"))

        let approved = engine.search("approved", limit: 36).map(\.item.char)
        #expect(approved.contains("✅"))
        #expect(approved.contains("👍"))

        // Nonsense query yields a clean empty state instead of padding
        #expect(engine.search("zxcvbnmqwerty", limit: 36).isEmpty)
    }

    @Test func genderedVariantsCollapseWhenNeutralCounterpartIsPresent() {
        let items = EmojiCatalog.loadBundled()
        let engine = EmojiSearchEngine(items: items)

        let fire = engine.search("fire", limit: 36).map(\.item.char)
        if fire.contains("🧑‍🚒") {
            #expect(!fire.contains("👨‍🚒"))
            #expect(!fire.contains("👩‍🚒"))
        }

        // Explicitly asking for gender keeps gendered variants
        let womanFire = engine.search("woman firefighter", limit: 12).map(\.item.char)
        #expect(womanFire.contains("👩‍🚒"))
    }

    @Test func semanticScoresLiftMatchesWithoutLexicalOverlapAndRejectWeakNoise() {
        let items = [
            EmojiItem(char: "🎯", name: "bullseye", category: .activities, keywords: ["target"]),
            EmojiItem(char: "🧠", name: "brain", category: .people, keywords: ["smart"]),
            EmojiItem(char: "🍕", name: "pizza", category: .food, keywords: ["cheese"]),
        ]
        let engine = EmojiSearchEngine(items: items)

        let matches = engine.search("cognition", limit: 10) { _, _ in
            [0.31, 0.72, 0.28]
        }
        // Only the genuinely strong semantic match survives; weak noise (0.31, 0.28) is filtered out
        #expect(matches.map(\.item.char) == ["🧠"])
    }

    @Test func singleEmojiActionDefaultsToControlCommandEAndMigratesSavedBindings() throws {
        let configuration = ShortcutConfiguration()
        let controlCommandE = KeyCombo(keyCode: KeyCode.e, modifiers: [.control, .command])
        #expect(WindowAction.emojiAndSymbols.title == "Emoji Search")
        #expect(WindowAction.emojiAndSymbols.rawValue == "emojiAndSymbols")
        #expect(WindowAction.emojiAndSymbols.behavior == .showEmojiAndSymbols)
        #expect(!WindowAction.emojiAndSymbols.needsAccessibility)
        #expect(!WindowAction.emojiAndSymbols.movesBetweenDisplays)
        #expect(configuration.shortcut(for: .emojiAndSymbols) == controlCommandE)
        #expect(configuration.action(for: controlCommandE) == .emojiAndSymbols)
        #expect(configuration.action(for: KeyCombo(keyCode: KeyCode.e, modifiers: [.command, .shift])) == nil)

        // Existing saved overrides under emojiAndSymbols still apply
        let json = #"{"emojiAndSymbols":{"combo":{"keyCode":14,"modifiers":12}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        #expect(decoded.shortcut(for: .emojiAndSymbols) == KeyCombo(keyCode: KeyCode.e, modifiers: [.command, .shift]))
    }
}
