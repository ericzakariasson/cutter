import Accelerate
import CutterCore
import Foundation
import NaturalLanguage

/// On-device semantic scorer backed by Apple's built-in `NLEmbedding.wordEmbedding(.english)`
/// and `Accelerate` (`vDSP_mmul`).
///
/// Builds deduplicated vocabulary and mean-pooled emoji matrices once (~50 ms for ~1,900 emojis)
/// off the main thread. Queries run in sub-millisecond time (~0.3 ms) with ~11 MB RSS and zero
/// bundled model weights.
final class EmojiSemanticIndex: @unchecked Sendable {
    private struct ReadyIndex {
        let embedding: NLEmbedding
        let dimension: Int
        let emojiCount: Int
        let vocabCount: Int
        let vocabMatrix: [Float]      // [vocabCount x dimension], row-major L2-normalized
        let emojiAvgMatrix: [Float]   // [emojiCount x dimension], row-major L2-normalized
        let emojiVocabIndices: [[Int]]
    }

    private let lock = NSLock()
    private var ready: ReadyIndex?
    private var isPrewarming = false

    init() {}

    /// Builds the vector index synchronously. Useful for CLI queries and tests.
    @discardableResult
    func buildSynchronously(items: [EmojiItem]) -> Bool {
        guard let built = Self.build(items: items) else {
            return false
        }
        lock.lock()
        ready = built
        lock.unlock()
        return true
    }

    /// Builds the vector index once on a background queue. Safe to call repeatedly.
    func prewarm(items: [EmojiItem], onReady: (() -> Void)? = nil) {
        lock.lock()
        if ready != nil {
            lock.unlock()
            onReady?()
            return
        }
        if isPrewarming {
            lock.unlock()
            return
        }
        isPrewarming = true
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let start = DispatchTime.now().uptimeNanoseconds
            let built = Self.build(items: items)
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0

            guard let self else { return }
            self.lock.lock()
            self.ready = built
            self.isPrewarming = false
            self.lock.unlock()

            if let built {
                NSLog("Cutter: emoji semantic index ready (%d emojis, %d vocab terms) in %.1f ms",
                      built.emojiCount, built.vocabCount, elapsedMs)
            } else {
                NSLog("Cutter: emoji semantic index unavailable; using lexical search only")
            }
            if let onReady {
                DispatchQueue.main.async(execute: onReady)
            }
        }
    }

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready != nil
    }

    /// Computes per-emoji semantic similarity scores in `0...1` aligned with the indexed items,
    /// or nil if the index is not ready or no query token has a known word vector.
    func score(query: String, activeTokens: [String]) -> [Float]? {
        lock.lock()
        let index = ready
        lock.unlock()
        guard let index, index.emojiCount > 0, index.vocabCount > 0 else {
            return nil
        }

        let dim = index.dimension
        var queryVecs: [[Float]] = []
        var querySum = [Float](repeating: 0, count: dim)

        for token in activeTokens {
            if let raw = Self.lookupVector(for: token, in: index.embedding) {
                let normalized = Self.normalize(raw)
                queryVecs.append(normalized)
                for k in 0..<dim {
                    querySum[k] += normalized[k]
                }
            }
        }

        guard !queryVecs.isEmpty else {
            return nil
        }

        let emojiCount = index.emojiCount
        let vocabCount = index.vocabCount

        // 1. Average-pooled document similarity: [emojiCount x dim] * [dim x 1]
        let queryAvg = Self.normalize(querySum)
        var avgScores = [Float](repeating: 0, count: emojiCount)
        vDSP_mmul(
            index.emojiAvgMatrix, 1,
            queryAvg, 1,
            &avgScores, 1,
            vDSP_Length(emojiCount), 1, vDSP_Length(dim)
        )

        // 2. Max-token alignment via one vDSP_mmul per query token over deduplicated vocabulary
        var maxAccum = [Float](repeating: 0, count: emojiCount)
        var vocabSims = [Float](repeating: 0, count: vocabCount)

        for qv in queryVecs {
            vDSP_mmul(
                index.vocabMatrix, 1,
                qv, 1,
                &vocabSims, 1,
                vDSP_Length(vocabCount), 1, vDSP_Length(dim)
            )
            for i in 0..<emojiCount {
                var best: Float = 0
                for tidx in index.emojiVocabIndices[i] {
                    let sim = vocabSims[tidx]
                    if sim > best {
                        best = sim
                    }
                }
                maxAccum[i] += best
            }
        }

        let invQ = 1.0 / Float(queryVecs.count)
        var combined = [Float](repeating: 0, count: emojiCount)
        for i in 0..<emojiCount {
            let maxSim = maxAccum[i] * invQ
            let avgSim = max(0, avgScores[i])
            combined[i] = 0.70 * maxSim + 0.30 * avgSim
        }
        return combined
    }

    // MARK: - Construction

    private static func build(items: [EmojiItem]) -> ReadyIndex? {
        guard !items.isEmpty, let embedding = NLEmbedding.wordEmbedding(for: .english) else {
            return nil
        }
        let dim = embedding.dimension
        guard dim > 0 else {
            return nil
        }

        var tokenToIdx: [String: Int] = [:]
        var vocabVecs: [[Float]] = []
        var emojiVocabIndices: [[Int]] = []
        var avgVecs: [[Float]] = []

        emojiVocabIndices.reserveCapacity(items.count)
        avgVecs.reserveCapacity(items.count)

        for item in items {
            let parts = [item.name] + item.keywords + item.shortcodes + item.vibes
            let uniqueTokens = Set(parts.flatMap(EmojiSearchEngine.tokenize))
                .filter { !EmojiSearchEngine.stopWords.contains($0) }

            var indices: [Int] = []
            var sum = [Float](repeating: 0, count: dim)
            var count = 0

            for token in uniqueTokens {
                if let idx = tokenToIdx[token] {
                    indices.append(idx)
                    let vec = vocabVecs[idx]
                    for k in 0..<dim {
                        sum[k] += vec[k]
                    }
                    count += 1
                } else if let raw = embedding.vector(for: token) {
                    let vec = normalize(raw.map(Float.init))
                    let idx = vocabVecs.count
                    tokenToIdx[token] = idx
                    vocabVecs.append(vec)
                    indices.append(idx)
                    for k in 0..<dim {
                        sum[k] += vec[k]
                    }
                    count += 1
                }
            }

            emojiVocabIndices.append(indices)
            avgVecs.append(count > 0 ? normalize(sum) : [Float](repeating: 0, count: dim))
        }

        guard !vocabVecs.isEmpty else {
            return nil
        }

        var vocabMatrix: [Float] = []
        vocabMatrix.reserveCapacity(vocabVecs.count * dim)
        for v in vocabVecs {
            vocabMatrix.append(contentsOf: v)
        }

        var avgMatrix: [Float] = []
        avgMatrix.reserveCapacity(avgVecs.count * dim)
        for v in avgVecs {
            avgMatrix.append(contentsOf: v)
        }

        return ReadyIndex(
            embedding: embedding,
            dimension: dim,
            emojiCount: items.count,
            vocabCount: vocabVecs.count,
            vocabMatrix: vocabMatrix,
            emojiAvgMatrix: avgMatrix,
            emojiVocabIndices: emojiVocabIndices
        )
    }

    private static func lookupVector(for token: String, in embedding: NLEmbedding) -> [Float]? {
        if let raw = embedding.vector(for: token) {
            return raw.map(Float.init)
        }
        // Simple English morphological fallback (e.g. "celebrating" -> "celebrate", "approved" -> "approve")
        for suffix in ["ing", "ed", "es", "s", "ly"] where token.hasSuffix(suffix) && token.count > suffix.count + 2 {
            let stem = String(token.dropLast(suffix.count))
            if let raw = embedding.vector(for: stem) {
                return raw.map(Float.init)
            }
            if let raw = embedding.vector(for: stem + "e") {
                return raw.map(Float.init)
            }
        }
        return nil
    }

    private static func normalize(_ v: [Float]) -> [Float] {
        var normSq: Float = 0
        vDSP_dotpr(v, 1, v, 1, &normSq, vDSP_Length(v.count))
        let norm = sqrt(normSq)
        guard norm > 1e-8 else {
            return v
        }
        var out = [Float](repeating: 0, count: v.count)
        var inv = 1.0 / norm
        vDSP_vsmul(v, 1, &inv, &out, 1, vDSP_Length(v.count))
        return out
    }
}
