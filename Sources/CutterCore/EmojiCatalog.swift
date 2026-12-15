import Foundation

/// Standard Unicode emoji groups, in canonical display order.
public enum EmojiCategory: Int, CaseIterable, Codable, Sendable, Identifiable {
    case smileys = 0
    case people = 1
    case nature = 2
    case food = 3
    case travel = 4
    case activities = 5
    case objects = 6
    case symbols = 7
    case flags = 8

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .smileys: return "Smileys"
        case .people: return "People"
        case .nature: return "Nature"
        case .food: return "Food"
        case .travel: return "Travel"
        case .activities: return "Activities"
        case .objects: return "Objects"
        case .symbols: return "Symbols"
        case .flags: return "Flags"
        }
    }

    public var symbolName: String {
        switch self {
        case .smileys: return "face.smiling"
        case .people: return "hand.wave"
        case .nature: return "leaf"
        case .food: return "cup.and.saucer"
        case .travel: return "airplane"
        case .activities: return "party.popper"
        case .objects: return "lightbulb"
        case .symbols: return "sparkles"
        case .flags: return "flag"
        }
    }
}

/// Fitzpatrick skin-tone preferences applied dynamically to skin-toneable base emojis.
public enum EmojiSkinTone: String, CaseIterable, Codable, Sendable, Identifiable {
    case `default`
    case light
    case mediumLight
    case medium
    case mediumDark
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .default: return "Default"
        case .light: return "Light"
        case .mediumLight: return "Medium-light"
        case .medium: return "Medium"
        case .mediumDark: return "Medium-dark"
        case .dark: return "Dark"
        }
    }

    /// Fitzpatrick modifier scalar, or nil for the neutral yellow default.
    public var modifierScalar: UnicodeScalar? {
        switch self {
        case .default: return nil
        case .light: return UnicodeScalar(0x1F3FB)
        case .mediumLight: return UnicodeScalar(0x1F3FC)
        case .medium: return UnicodeScalar(0x1F3FD)
        case .mediumDark: return UnicodeScalar(0x1F3FE)
        case .dark: return UnicodeScalar(0x1F3FF)
        }
    }

    public var swatch: String {
        switch self {
        case .default: return "🖐️"
        case .light: return "🖐🏻"
        case .mediumLight: return "🖐🏼"
        case .medium: return "🖐🏽"
        case .mediumDark: return "🖐🏾"
        case .dark: return "🖐🏿"
        }
    }

    public var next: EmojiSkinTone {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else {
            return .default
        }
        return all[(index + 1) % all.count]
    }

    /// Applies this skin tone to a single-modifier skin-toneable base emoji per UTS #51.
    public func apply(to item: EmojiItem) -> String {
        guard item.supportsSkinTone, let modifier = modifierScalar else {
            return item.char
        }
        return Self.apply(modifier: modifier, to: item.char)
    }

    public static func apply(modifier: UnicodeScalar, to base: String) -> String {
        let scalars = Array(base.unicodeScalars)
        guard let first = scalars.first else {
            return base
        }
        let vs16 = UnicodeScalar(0xFE0F)!
        let zwj = UnicodeScalar(0x200D)!
        var result: [UnicodeScalar] = []
        result.reserveCapacity(scalars.count + 1)

        if scalars.contains(zwj) {
            result.append(first)
            result.append(modifier)
            var index = 1
            if index < scalars.count, scalars[index] == vs16 {
                index += 1
            }
            if index < scalars.count {
                result.append(contentsOf: scalars[index...])
            }
        } else {
            if scalars.last == vs16 {
                result.append(contentsOf: scalars.dropLast())
            } else {
                result.append(contentsOf: scalars)
            }
            result.append(modifier)
        }
        return String(String.UnicodeScalarView(result))
    }
}

/// One base emoji in the bundled Unicode CLDR catalog.
public struct EmojiItem: Identifiable, Equatable, Codable, Sendable {
    public var id: String { char }

    public let char: String
    public let name: String
    public let category: EmojiCategory
    public let keywords: [String]
    public let shortcodes: [String]
    public let vibes: [String]
    public let supportsSkinTone: Bool
    /// Commonality tier (0..3); higher values win tie-breaks among close matches.
    public let popularityTier: Int

    public init(
        char: String,
        name: String,
        category: EmojiCategory,
        keywords: [String] = [],
        shortcodes: [String] = [],
        vibes: [String] = [],
        supportsSkinTone: Bool = false,
        popularityTier: Int = 0
    ) {
        self.char = char
        self.name = name
        self.category = category
        self.keywords = keywords
        self.shortcodes = shortcodes
        self.vibes = vibes
        self.supportsSkinTone = supportsSkinTone
        self.popularityTier = popularityTier
    }

    public var primaryShortcode: String? {
        shortcodes.first.map { ":\($0):" }
    }

    private enum CodingKeys: String, CodingKey {
        case char = "c"
        case name = "n"
        case category = "g"
        case keywords = "k"
        case shortcodes = "s"
        case vibes = "v"
        case supportsSkinTone = "t"
        case popularityTier = "p"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        char = try container.decode(String.self, forKey: .char)
        name = try container.decode(String.self, forKey: .name)
        category = try container.decode(EmojiCategory.self, forKey: .category)
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        shortcodes = try container.decodeIfPresent([String].self, forKey: .shortcodes) ?? []
        vibes = try container.decodeIfPresent([String].self, forKey: .vibes) ?? []
        supportsSkinTone = try container.decodeIfPresent(Bool.self, forKey: .supportsSkinTone) ?? false
        popularityTier = try container.decodeIfPresent(Int.self, forKey: .popularityTier) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(char, forKey: .char)
        try container.encode(name, forKey: .name)
        try container.encode(category, forKey: .category)
        if !keywords.isEmpty { try container.encode(keywords, forKey: .keywords) }
        if !shortcodes.isEmpty { try container.encode(shortcodes, forKey: .shortcodes) }
        if !vibes.isEmpty { try container.encode(vibes, forKey: .vibes) }
        if supportsSkinTone { try container.encode(true, forKey: .supportsSkinTone) }
        if popularityTier > 0 { try container.encode(popularityTier, forKey: .popularityTier) }
    }
}

/// Loads Cutter's bundled Unicode CLDR emoji catalog.
public enum EmojiCatalog {
    public static let resourceName = "emoji-catalog"
    public static let resourceExtension = "json"

    /// Resolves the bundled catalog URL, checking the app bundle first (`Cutter.app/Contents/Resources`)
    /// and falling back to SwiftPM's module bundle (`swift test`).
    public static func bundledURL() -> URL? {
        if let appURL = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension) {
            return appURL
        }
        #if SWIFT_PACKAGE
        if let moduleURL = Bundle.module.url(forResource: resourceName, withExtension: resourceExtension) {
            return moduleURL
        }
        #endif
        return nil
    }

    public static func loadBundled() -> [EmojiItem] {
        guard let url = bundledURL(), let data = try? Data(contentsOf: url) else {
            return []
        }
        return (try? decode(data)) ?? []
    }

    public static func decode(_ data: Data) throws -> [EmojiItem] {
        try JSONDecoder().decode([EmojiItem].self, from: data)
    }
}

/// Backing storage for emoji recents and skin-tone preference.
public protocol EmojiPreferencesStorage: AnyObject {
    func stringArray(forKey defaultName: String) -> [String]?
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
}

extension UserDefaults: EmojiPreferencesStorage {}

public final class InMemoryEmojiStorage: EmojiPreferencesStorage {
    private var values: [String: Any] = [:]

    public init() {}

    public func stringArray(forKey defaultName: String) -> [String]? {
        values[defaultName] as? [String]
    }

    public func string(forKey defaultName: String) -> String? {
        values[defaultName] as? String
    }

    public func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }
}

/// Persists recently used base emojis (MRU) and the user's preferred skin tone.
public final class EmojiRecentsStore {
    public static let defaultMaxRecents = 18
    public static let recentsKey = "emojiRecents"
    public static let skinToneKey = "emojiSkinTone"

    private let storage: EmojiPreferencesStorage
    public let maxRecents: Int

    public init(storage: EmojiPreferencesStorage = UserDefaults.standard, maxRecents: Int = defaultMaxRecents) {
        self.storage = storage
        self.maxRecents = maxRecents
    }

    public func loadRecents() -> [String] {
        Array((storage.stringArray(forKey: Self.recentsKey) ?? []).prefix(maxRecents))
    }

    @discardableResult
    public func recordUsage(of baseChar: String) -> [String] {
        var list = loadRecents()
        list.removeAll { $0 == baseChar }
        list.insert(baseChar, at: 0)
        if list.count > maxRecents {
            list = Array(list.prefix(maxRecents))
        }
        storage.set(list, forKey: Self.recentsKey)
        return list
    }

    public func loadSkinTone() -> EmojiSkinTone {
        guard let raw = storage.string(forKey: Self.skinToneKey),
              let tone = EmojiSkinTone(rawValue: raw)
        else {
            return .default
        }
        return tone
    }

    public func saveSkinTone(_ tone: EmojiSkinTone) {
        storage.set(tone.rawValue, forKey: Self.skinToneKey)
    }
}
