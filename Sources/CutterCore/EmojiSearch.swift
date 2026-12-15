import Foundation

/// Hybrid emoji search combining pre-tokenized lexical, shortcode, CLDR keyword, vibe-tag,
/// prefix, edit-distance typo, and compound-word matching with pluggable semantic vector
/// similarity scores and commonality tie-breaking.
///
/// Pure Swift with no AppKit or NaturalLanguage dependency so ranking logic is fully
/// unit-tested in `CutterCoreTests`.
public final class EmojiSearchEngine: @unchecked Sendable {
    public struct Match: Equatable, Sendable {
        public let item: EmojiItem
        public let score: Float

        public init(item: EmojiItem, score: Float) {
            self.item = item
            self.score = score
        }
    }

    /// Pluggable semantic scorer returning cosine similarity scores (aligned with `items`,
    /// typically in `0...1`) for the query and its active tokens, or nil when unavailable.
    public typealias SemanticScorer = (_ query: String, _ activeTokens: [String]) -> [Float]?

    public static let stopWords: Set<String> = [
        "a", "an", "the", "of", "with", "in", "on", "to", "for", "and", "or",
        "is", "it", "face", "person", "button", "sign",
    ]

    public let items: [EmojiItem]
    public let itemsByChar: [String: EmojiItem]
    public let itemsByCategory: [EmojiCategory: [EmojiItem]]
    public let popularDefaults: [EmojiItem]

    private struct PreparedItem {
        let nameLower: String
        let shortcodesLower: [String]
        let keywordsLower: [String]
        let vibesLower: [String]
        let primaryTokens: Set<String>
        let vibeTokens: Set<String>
    }

    private let prepared: [PreparedItem]
    private let vocabStrings: [String]
    private let vocabBytes: [[UInt8]]
    private let vocabToEmojiIndices: [[Int]]
    private let vocabIndexByString: [String: Int]

    public init(items: [EmojiItem]) {
        self.items = items

        var byChar: [String: EmojiItem] = [:]
        byChar.reserveCapacity(items.count)
        var byCategory: [EmojiCategory: [EmojiItem]] = [:]
        var prep: [PreparedItem] = []
        prep.reserveCapacity(items.count)

        var tokenToIdx: [String: Int] = [:]
        var vStrings: [String] = []
        var vToEmoji: [[Int]] = []

        for (index, item) in items.enumerated() {
            byChar[item.char] = item
            byCategory[item.category, default: []].append(item)

            let nameL = item.name.lowercased()
            let scL = item.shortcodes.map { $0.lowercased() }
            let kwL = item.keywords.map { $0.lowercased() }
            let vbL = item.vibes.map { $0.lowercased() }

            let primaryToks = Set(([nameL] + scL + kwL).flatMap(Self.tokenize))
            let vibeToks = Set(vbL.flatMap(Self.tokenize))
            let allToks = primaryToks.union(vibeToks)

            for token in allToks {
                if let vi = tokenToIdx[token] {
                    vToEmoji[vi].append(index)
                } else {
                    let vi = vStrings.count
                    tokenToIdx[token] = vi
                    vStrings.append(token)
                    vToEmoji.append([index])
                }
            }

            prep.append(PreparedItem(
                nameLower: nameL,
                shortcodesLower: scL,
                keywordsLower: kwL,
                vibesLower: vbL,
                primaryTokens: primaryToks,
                vibeTokens: vibeToks
            ))
        }

        self.itemsByChar = byChar
        self.itemsByCategory = byCategory
        self.prepared = prep
        self.vocabStrings = vStrings
        self.vocabBytes = vStrings.map { Array($0.utf8) }
        self.vocabToEmojiIndices = vToEmoji
        self.vocabIndexByString = tokenToIdx

        self.popularDefaults = items
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.popularityTier != rhs.element.popularityTier {
                    return lhs.element.popularityTier > rhs.element.popularityTier
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public static func tokenize(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split { !$0.isLetter && !$0.isNumber && $0 != "+" }
            .map(String.init)
    }

    /// Searches emojis matching `query`. Returns up to `limit` matches sorted best-first.
    public func search(
        _ query: String,
        limit: Int = 36,
        recentChars: Set<String> = [],
        semanticScorer: SemanticScorer? = nil
    ) -> [Match] {
        let trimmed = query
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !items.isEmpty else {
            return []
        }

        let clean = trimmed.replacingOccurrences(of: ":", with: "")
        let underscored = clean.replacingOccurrences(of: " ", with: "_")
        let rawTokens = Self.tokenize(trimmed)
        let contentTokens = rawTokens.filter { !Self.stopWords.contains($0) }
        let activeTokens = contentTokens.isEmpty ? rawTokens : contentTokens

        let count = items.count
        var lexicalScores = [Float](repeating: 0, count: count)
        var tokenHits = [Float](repeating: 0, count: count)

        for token in activeTokens {
            let tokenBytes = Array(token.utf8)
            var foundDirect = false

            if let exactIdx = vocabIndexByString[token] {
                foundDirect = true
                for ei in vocabToEmojiIndices[exactIdx] {
                    let weight: Float = prepared[ei].primaryTokens.contains(token) ? 1.0 : 0.92
                    tokenHits[ei] += weight
                }
            }

            if token.count >= 2 {
                for (vi, vocab) in vocabStrings.enumerated() where vocab != token && vocab.hasPrefix(token) {
                    foundDirect = true
                    let prefixWeight: Float = token.count >= 3 ? 0.76 : 0.62
                    for ei in vocabToEmojiIndices[vi] {
                        tokenHits[ei] += prefixWeight
                    }
                }
            }

            // Typo tolerance (edit distance <= 1) and compound-word fallback when no direct hit
            if !foundDirect && token.count >= 4 {
                var foundTypo = false
                for (vi, vb) in vocabBytes.enumerated() {
                    if Self.editDistanceAtMostOne(tokenBytes, vb) {
                        foundTypo = true
                        for ei in vocabToEmojiIndices[vi] {
                            tokenHits[ei] += 0.68
                        }
                    }
                }
                // Compound / subword fallback (e.g. "cashflow" -> "cash", "brokenhearted" -> "broken"+"heart", "oopsie" -> "oops")
                if !foundTypo && token.count >= 5 {
                    for (vi, vocab) in vocabStrings.enumerated() where vocab.count >= 4 && vocab.count < token.count && token.contains(vocab) {
                        let coverage = Float(vocab.count) / Float(token.count)
                        let subWeight: Float = 0.45 + 0.30 * coverage
                        for ei in vocabToEmojiIndices[vi] {
                            tokenHits[ei] += subWeight
                        }
                    }
                }
            }
        }

        let invTokens: Float = activeTokens.isEmpty ? 0 : 1.0 / Float(activeTokens.count)
        let isMultiWord = clean.contains(" ")

        for i in 0..<count {
            let p = prepared[i]
            var lex: Float = 0

            if p.nameLower == clean || p.shortcodesLower.contains(clean) || p.shortcodesLower.contains(underscored) {
                lex = 1.00
            } else if isMultiWord, let idx = p.vibesLower.firstIndex(of: clean) {
                // Multi-word colloquial phrases (e.g. "ship it", "mind blown", "friday vibes")
                lex = 0.98 - Float(min(idx, 5)) * 0.04
            } else if p.keywordsLower.contains(clean) {
                lex = 0.94
            } else if let idx = p.vibesLower.firstIndex(of: clean) {
                // Primary vibe tags get a clear advantage over secondary tags and incidental token hits
                lex = 0.93 - Float(min(idx, 5)) * 0.03
            } else if p.nameLower.hasPrefix(clean) || p.shortcodesLower.contains(where: { $0.hasPrefix(clean) || $0.hasPrefix(underscored) }) {
                lex = 0.84
            } else if p.keywordsLower.contains(where: { $0.hasPrefix(clean) && (isMultiWord || !$0.contains(" ")) }) {
                lex = 0.77
            } else if let idx = p.vibesLower.firstIndex(where: { $0.hasPrefix(clean) && (isMultiWord || !$0.contains(" ")) }) {
                lex = 0.75 - Float(min(idx, 5)) * 0.01
            } else if isMultiWord && (p.nameLower.contains(clean) || p.keywordsLower.contains(where: { $0.contains(clean) }) || p.vibesLower.contains(where: { $0.contains(clean) })) {
                lex = 0.82
            }

            if tokenHits[i] > 0 {
                let ratio = min(1.0, tokenHits[i] * invTokens)
                lex = max(lex, 0.28 + 0.48 * ratio)
            }
            lexicalScores[i] = lex
        }

        let semanticScores = semanticScorer?(trimmed, activeTokens)
        let hasSemantic = semanticScores?.count == count

        var candidates: [(index: Int, score: Float)] = []
        candidates.reserveCapacity(min(count, 128))

        // Minimum semantic threshold prevents unrelated noise when a query has no matches
        let semanticFloor: Float = 0.27

        for i in 0..<count {
            let lex = lexicalScores[i]
            let semRaw: Float = hasSemantic ? max(0, semanticScores![i]) : 0
            let sem: Float = semRaw >= semanticFloor ? semRaw : 0

            guard lex > 0 || sem > 0 else {
                continue
            }

            var total = lex * 1.25 + sem * 0.85
            // Gentle commonality tie-breaker so iconic emojis lead close matches
            total += Float(items[i].popularityTier) * 0.055
            if recentChars.contains(items[i].char) {
                total += 0.03
            }
            candidates.append((i, total))
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.index < rhs.index
        }

        return candidates.prefix(limit).map { Match(item: items[$0.index], score: $0.score) }
    }

    /// True if ASCII/UTF-8 byte sequences `a` and `b` are within Damerau-Levenshtein distance 1.
    public static func editDistanceAtMostOne(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        let m = a.count
        let n = b.count
        if abs(m - n) > 1 { return false }
        if m == n {
            var diffs = 0
            var i = 0
            while i < m {
                if a[i] != b[i] {
                    if i + 1 < m && a[i] == b[i + 1] && a[i + 1] == b[i] {
                        diffs += 1
                        i += 2
                        if diffs > 1 { return false }
                        continue
                    }
                    diffs += 1
                    if diffs > 1 { return false }
                }
                i += 1
            }
            return diffs <= 1
        }
        let short = m < n ? a : b
        let long = m < n ? b : a
        var i = 0
        var j = 0
        var diffs = 0
        while i < short.count && j < long.count {
            if short[i] != long[j] {
                diffs += 1
                if diffs > 1 { return false }
                j += 1
            } else {
                i += 1
                j += 1
            }
        }
        return true
    }
}
