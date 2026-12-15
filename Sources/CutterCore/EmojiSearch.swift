import Foundation

/// Hybrid emoji search combining pre-tokenized lexical, shortcode, CLDR keyword, vibe-tag,
/// prefix, edit-distance typo, and compound-word matching with pluggable semantic vector
/// similarity scores, relevance cutoffs, gendered-variant collapsing, and commonality tie-breaking.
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

    private static let genderQueryWords: Set<String> = [
        "man", "men", "woman", "women", "male", "female", "boy", "girl", "guy", "lady", "beard",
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
        let neutralBaseChar: String?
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
                vibeTokens: vibeToks,
                neutralBaseChar: Self.neutralCounterpart(of: item.char)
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

    /// Searches emojis matching `query` with strict relevance filtering so results narrow
    /// cleanly as each character is typed and never pad the grid with weak noise.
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
        guard !clean.isEmpty else {
            return []
        }
        let underscored = clean.replacingOccurrences(of: " ", with: "_")
        let rawTokens = Self.tokenize(trimmed)
        let contentTokens = rawTokens.filter { !Self.stopWords.contains($0) }
        let activeTokens = contentTokens.isEmpty ? rawTokens : contentTokens
        let isSingleChar = clean.count == 1
        let isMultiWord = clean.contains(" ")
        let queryMentionsGender = rawTokens.contains { Self.genderQueryWords.contains($0) }

        let count = items.count
        var lexicalScores = [Float](repeating: 0, count: count)
        var tokenHits = [Float](repeating: 0, count: count)

        if !isSingleChar {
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
                        let prefixWeight: Float = token.count >= 3 ? 0.78 : 0.64
                        for ei in vocabToEmojiIndices[vi] {
                            tokenHits[ei] += prefixWeight
                        }
                    }
                }

                // Typo tolerance (edit distance <= 1) and compound fallback when no direct hit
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
        }

        let invTokens: Float = activeTokens.isEmpty ? 0 : 1.0 / Float(activeTokens.count)
        var bestLex: Float = 0

        for i in 0..<count {
            let p = prepared[i]
            var lex: Float = 0

            if isSingleChar {
                // Single-letter queries match clean leading prefixes only (no noisy 1-letter word vectors)
                if p.nameLower.hasPrefix(clean) || p.shortcodesLower.contains(where: { $0.hasPrefix(clean) }) {
                    lex = 0.85
                } else if p.keywordsLower.contains(where: { $0.hasPrefix(clean) }) || p.vibesLower.contains(where: { $0.hasPrefix(clean) }) {
                    lex = 0.70
                }
            } else {
                if p.nameLower == clean || p.shortcodesLower.contains(clean) || p.shortcodesLower.contains(underscored) {
                    lex = 1.00
                } else if isMultiWord, let idx = p.vibesLower.firstIndex(of: clean) {
                    lex = 0.98 - Float(min(idx, 5)) * 0.04
                } else if p.keywordsLower.contains(clean) {
                    lex = 0.94
                } else if let idx = p.vibesLower.firstIndex(of: clean) {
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
            }

            if lex > bestLex {
                bestLex = lex
            }
            lexicalScores[i] = lex
        }

        // Skip semantic vector scoring for 1-letter queries where word vectors are noise
        let semanticScores = isSingleChar ? nil : semanticScorer?(trimmed, activeTokens)
        let hasSemantic = semanticScores?.count == count

        // Strict relevance thresholds:
        // - When strong lexical hits exist, only pull in very strong semantic neighbors (>= 0.56)
        // - When searching an unseen semantic term (no strong lexical hits), require >= 0.44
        let hasStrongLexical = bestLex >= 0.80
        let semanticOnlyFloor: Float = hasStrongLexical ? 0.56 : 0.44

        var candidates: [(index: Int, score: Float, lex: Float, sem: Float)] = []
        candidates.reserveCapacity(min(count, 64))

        for i in 0..<count {
            let lex = lexicalScores[i]
            let semRaw: Float = hasSemantic ? max(0, semanticScores![i]) : 0

            if lex == 0 && semRaw < semanticOnlyFloor {
                continue
            }
            // Drop weak partial single-token overlaps on multi-word queries that already have exact phrase hits
            if hasStrongLexical && lex > 0 && lex < 0.55 && semRaw < 0.42 {
                continue
            }

            let semBoost: Float = semRaw >= 0.30 ? semRaw : 0
            var total = lex * 1.25 + semBoost * 0.85
            total += Float(items[i].popularityTier) * 0.055
            if recentChars.contains(items[i].char) {
                total += 0.03
            }
            candidates.append((i, total, lex, semRaw))
        }

        guard !candidates.isEmpty else {
            return []
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.index < rhs.index
        }

        let topScore = candidates[0].score
        // Relative quality cutoff prevents padding the grid with weak tail matches
        let relativeCutoff: Float = hasStrongLexical ? (topScore * 0.58) : (topScore * 0.78)
        let effectiveLimit = hasStrongLexical ? limit : min(limit, 12)

        var results: [Match] = []
        results.reserveCapacity(min(candidates.count, effectiveLimit))
        var includedChars: Set<String> = []

        for candidate in candidates {
            if results.count >= effectiveLimit {
                break
            }
            // Keep direct strong lexical matches (>= 0.74) even when the #1 match has a huge exact-match bonus,
            // while filtering weak tail noise cleanly by relative score.
            if candidate.score < relativeCutoff && candidate.lex < 0.74 {
                continue
            }

            let item = items[candidate.index]
            if !queryMentionsGender, let neutral = prepared[candidate.index].neutralBaseChar, includedChars.contains(neutral) {
                continue
            }
            includedChars.insert(item.char)
            results.append(Match(item: item, score: candidate.score))
        }

        return results
    }

    /// Returns the gender-neutral base emoji for gendered ZWJ variants (`man X` / `woman X` / `X‍♂️` / `X‍♀️`),
    /// so search results do not repeat three near-identical variants unless the query asks for gender.
    public static func neutralCounterpart(of char: String) -> String? {
        let scalars = Array(char.unicodeScalars)
        let zwj = UnicodeScalar(0x200D)!
        let vs16 = UnicodeScalar(0xFE0F)!
        let male = UnicodeScalar(0x2642)!
        let female = UnicodeScalar(0x2640)!
        let man = UnicodeScalar(0x1F468)!
        let woman = UnicodeScalar(0x1F469)!
        let person = UnicodeScalar(0x1F9D1)!

        guard scalars.contains(zwj) else {
            return nil
        }

        // Pattern 1: <base> + ZWJ + ♂/♀ (+ optional VS16) -> <base>
        if let zwjIdx = scalars.lastIndex(of: zwj), zwjIdx + 1 < scalars.count {
            let gender = scalars[zwjIdx + 1]
            if gender == male || gender == female {
                let tailValid = (zwjIdx + 2 == scalars.count) || (zwjIdx + 2 == scalars.count - 1 && scalars[zwjIdx + 2] == vs16)
                if tailValid, zwjIdx > 0 {
                    let base = String(String.UnicodeScalarView(scalars[0..<zwjIdx]))
                    return base
                }
            }
        }

        // Pattern 2: 👨/👩 + ZWJ + <role> -> 🧑 + ZWJ + <role>
        if scalars.count >= 3, (scalars[0] == man || scalars[0] == woman), scalars[1] == zwj {
            var replaced = scalars
            replaced[0] = person
            return String(String.UnicodeScalarView(replaced))
        }

        return nil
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
