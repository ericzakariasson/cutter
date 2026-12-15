import AppKit
import CutterCore
import Foundation

/// State and keyboard command model for Cutter's custom semantic emoji bar.
///
/// Follows the click-free type-to-search pattern of `ClipboardPanelModel`: there is no
/// focused `NSTextField`; typing anywhere while the bar is open updates `query` and runs
/// instant hybrid semantic search.
final class EmojiBarModel: ObservableObject {
    enum CategoryTab: Equatable, Hashable, Identifiable {
        case recents
        case category(EmojiCategory)

        var id: String {
            switch self {
            case .recents: return "recents"
            case .category(let cat): return "cat-\(cat.rawValue)"
            }
        }

        var title: String {
            switch self {
            case .recents: return "Recents"
            case .category(let cat): return cat.title
            }
        }

        var symbolName: String {
            switch self {
            case .recents: return "clock"
            case .category(let cat): return cat.symbolName
            }
        }

        static var allTabs: [CategoryTab] {
            [.recents] + EmojiCategory.allCases.map { .category($0) }
        }
    }

    enum Command: Equatable {
        case moveLeft
        case moveRight
        case moveUp
        case moveDown
        case nextCategory
        case previousCategory
        case insertSelected
        case copySelected
        case insertAt(Int)
        case cycleSkinTone
        case openSystemPicker
        case type(String)
        case deleteBackward
        case deleteWordBackward
        case selectAll
        case escape
        case close
    }

    struct Environment {
        var close: () -> Void = {}
        var insertEmoji: (String) -> Void = { _ in }
        var copyEmoji: (String) -> Void = { _ in }
        var openSystemPicker: () -> Void = {}
        var canPaste: () -> Bool = { AXIsProcessTrusted() }
    }

    static let columns = 9
    static let queryLimit = 100
    static let maxSearchResults = 54

    let engine: EmojiSearchEngine
    let store: EmojiRecentsStore
    var semanticScorer: EmojiSearchEngine.SemanticScorer?
    var environment: Environment

    @Published private(set) var query = ""
    @Published private(set) var queryIsSelected = false
    @Published private(set) var selectedTab: CategoryTab = .recents
    @Published private(set) var skinTone: EmojiSkinTone
    @Published private(set) var recents: [String]
    @Published private(set) var visible: [EmojiItem] = []
    @Published var selectedIndex: Int = 0

    init(
        engine: EmojiSearchEngine,
        store: EmojiRecentsStore = EmojiRecentsStore(),
        semanticScorer: EmojiSearchEngine.SemanticScorer? = nil,
        environment: Environment = Environment()
    ) {
        self.engine = engine
        self.store = store
        self.semanticScorer = semanticScorer
        self.environment = environment
        self.skinTone = store.loadSkinTone()
        self.recents = store.loadRecents()
        refreshVisible()
    }

    var isSearching: Bool {
        !query.isEmpty
    }

    var canPaste: Bool {
        environment.canPaste()
    }

    var selectedItem: EmojiItem? {
        guard selectedIndex >= 0, selectedIndex < visible.count else {
            return nil
        }
        return visible[selectedIndex]
    }

    func displayedChar(for item: EmojiItem) -> String {
        skinTone.apply(to: item)
    }

    // MARK: - Lifecycle

    func prepare() {
        recents = store.loadRecents()
        skinTone = store.loadSkinTone()
        query = ""
        queryIsSelected = false
        selectedTab = .recents
        refreshVisible()
        selectedIndex = 0
    }

    func panelClosed() {
        if !query.isEmpty {
            query = ""
            queryIsSelected = false
            selectedTab = .recents
            refreshVisible()
            selectedIndex = 0
        }
    }

    /// Re-runs the current search once the background semantic index finishes warming up.
    func refreshSearchIfActive() {
        guard isSearching else { return }
        let previouslySelected = selectedItem?.char
        refreshVisible()
        if let prev = previouslySelected, let idx = visible.firstIndex(where: { $0.char == prev }) {
            selectedIndex = idx
        } else {
            selectedIndex = 0
        }
    }

    // MARK: - Actions

    func selectTab(_ tab: CategoryTab) {
        selectedTab = tab
        if isSearching {
            query = ""
            queryIsSelected = false
        }
        refreshVisible()
        selectedIndex = 0
    }

    func setSkinTone(_ tone: EmojiSkinTone) {
        skinTone = tone
        store.saveSkinTone(tone)
    }

    func insert(_ item: EmojiItem) {
        let rendered = displayedChar(for: item)
        recents = store.recordUsage(of: item.char)
        environment.close()
        environment.insertEmoji(rendered)
    }

    func copy(_ item: EmojiItem) {
        let rendered = displayedChar(for: item)
        recents = store.recordUsage(of: item.char)
        environment.close()
        environment.copyEmoji(rendered)
    }

    func perform(_ command: Command) {
        switch command {
        case .moveLeft:
            if selectedIndex > 0 {
                selectedIndex -= 1
            }
        case .moveRight:
            if selectedIndex + 1 < visible.count {
                selectedIndex += 1
            }
        case .moveUp:
            if selectedIndex >= Self.columns {
                selectedIndex -= Self.columns
            }
        case .moveDown:
            let next = selectedIndex + Self.columns
            if next < visible.count {
                selectedIndex = next
            } else if !visible.isEmpty, selectedIndex / Self.columns < (visible.count - 1) / Self.columns {
                selectedIndex = visible.count - 1
            }
        case .nextCategory:
            if isSearching {
                perform(.moveRight)
            } else {
                stepCategory(by: 1)
            }
        case .previousCategory:
            if isSearching {
                perform(.moveLeft)
            } else {
                stepCategory(by: -1)
            }
        case .insertSelected:
            if let item = selectedItem {
                insert(item)
            }
        case .copySelected:
            if let item = selectedItem {
                copy(item)
            }
        case .insertAt(let oneBased):
            let index = oneBased - 1
            if index >= 0, index < visible.count {
                selectedIndex = index
                insert(visible[index])
            }
        case .cycleSkinTone:
            setSkinTone(skinTone.next)
        case .openSystemPicker:
            environment.close()
            environment.openSystemPicker()
        case .type(let text):
            appendToQuery(text)
        case .deleteBackward:
            if queryIsSelected {
                setQuery("")
            } else if !query.isEmpty {
                setQuery(String(query.dropLast()))
            }
        case .deleteWordBackward:
            if queryIsSelected {
                setQuery("")
            } else if !query.isEmpty {
                var trimmed = query
                while trimmed.last?.isWhitespace == true {
                    trimmed.removeLast()
                }
                while let last = trimmed.last, !last.isWhitespace {
                    trimmed.removeLast()
                }
                setQuery(trimmed)
            }
        case .selectAll:
            if !query.isEmpty {
                queryIsSelected = true
            }
        case .escape:
            if !query.isEmpty {
                setQuery("")
            } else {
                environment.close()
            }
        case .close:
            environment.close()
        }
    }

    // MARK: - Key mapping

    func command(for event: NSEvent) -> Command? {
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased()

        switch (modifiers, keyCode) {
        case ([], KeyCode.escape):
            return .escape
        case ([.command], _) where chars == "w":
            return .close
        case ([.command], _) where chars == "a":
            return .selectAll
        case ([.command], _) where chars == "c":
            return .copySelected
        case ([.command], _) where chars == "t":
            return .cycleSkinTone
        case ([.command], _) where chars == "e":
            return .openSystemPicker
        case ([.command], _) where chars.flatMap({ Int($0) }).map({ (1...9).contains($0) }) == true:
            if let num = chars.flatMap(Int.init) {
                return .insertAt(num)
            }
            return nil
        case ([], KeyCode.returnKey), ([], KeyCode.keypadEnter):
            return .insertSelected
        case ([.option], KeyCode.returnKey), ([.option], KeyCode.keypadEnter):
            return .copySelected
        case ([], KeyCode.leftArrow):
            return .moveLeft
        case ([], KeyCode.rightArrow):
            return .moveRight
        case ([], KeyCode.upArrow):
            return .moveUp
        case ([], KeyCode.downArrow):
            return .moveDown
        case ([], KeyCode.tab):
            return .nextCategory
        case ([.shift], KeyCode.tab):
            return .previousCategory
        case ([], KeyCode.delete), ([.shift], KeyCode.delete):
            return .deleteBackward
        case ([.option], KeyCode.delete), ([.command], KeyCode.delete):
            return .deleteWordBackward
        case ([], KeyCode.space), ([.shift], KeyCode.space):
            return query.isEmpty ? nil : .type(" ")
        default:
            break
        }

        // Plain printable characters (including Shift/Option accents) type into the search query
        guard modifiers.isSubset(of: [.shift, .option]),
              let typed = event.characters,
              Self.isPrintable(typed)
        else {
            return nil
        }
        return .type(typed)
    }

    static func isPrintable(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar.value != 0x7F
                && !(0xF700...0xF8FF).contains(scalar.value) // AppKit function keys
        }
    }

    // MARK: - Helpers

    private func appendToQuery(_ text: String) {
        let base = queryIsSelected ? "" : query
        let combined = base + text
        guard combined.count <= Self.queryLimit else {
            return
        }
        setQuery(combined)
    }

    private func setQuery(_ newQuery: String) {
        query = newQuery
        queryIsSelected = false
        refreshVisible()
        selectedIndex = 0
    }

    private func stepCategory(by delta: Int) {
        let tabs = CategoryTab.allTabs
        guard let current = tabs.firstIndex(of: selectedTab) else { return }
        let next = (current + delta + tabs.count) % tabs.count
        selectTab(tabs[next])
    }

    private func refreshVisible() {
        if isSearching {
            let matches = engine.search(
                query,
                limit: Self.maxSearchResults,
                recentChars: Set(recents),
                semanticScorer: semanticScorer
            )
            visible = matches.map(\.item)
            return
        }

        switch selectedTab {
        case .recents:
            var list: [EmojiItem] = []
            var seen: Set<String> = []
            for char in recents {
                if let item = engine.itemsByChar[char], seen.insert(item.char).inserted {
                    list.append(item)
                }
            }
            for item in engine.popularDefaults {
                if seen.insert(item.char).inserted {
                    list.append(item)
                }
                if list.count >= 54 {
                    break
                }
            }
            visible = list
        case .category(let category):
            visible = engine.itemsByCategory[category] ?? []
        }
    }
}
