import AppKit
import CutterCore
import SwiftUI

/// CLI helpers for verifying semantic emoji search and rendering off-screen emoji bar snapshots.
/// Never touches the live pasteboard, user preferences, or desktop screen.
enum EmojiBarCLI {
    /// Runs live semantic search against Cutter's bundled catalog and `EmojiSemanticIndex`
    /// and prints top matches for each query argument.
    static func search(queries: [String]) -> Int32 {
        guard !queries.isEmpty else {
            print("usage: Cutter --search-emoji <query> [<query> ...]")
            return 2
        }
        let items = EmojiCatalog.loadBundled()
        guard !items.isEmpty else {
            print("Failed: bundled emoji catalog could not be loaded")
            return 1
        }
        let engine = EmojiSearchEngine(items: items)
        let semanticIndex = EmojiSemanticIndex()
        let semanticReady = semanticIndex.buildSynchronously(items: items)
        let scorer: EmojiSearchEngine.SemanticScorer? = semanticReady
            ? { query, tokens in semanticIndex.score(query: query, activeTokens: tokens) }
            : nil

        for query in queries {
            let matches = engine.search(query, limit: EmojiBarModel.maxSearchResults, semanticScorer: scorer)
            let preview = matches.prefix(8).map { "\($0.item.char) \($0.item.name)" }.joined(separator: " | ")
            print("\(query) (\(matches.count) matches): \(preview)")
        }
        return 0
    }

    /// Renders Cutter's custom emoji bar off-screen into a Retina PNG at `path`, showing either
    /// the empty recents state or live semantic results for `query`.
    static func snapshot(to path: String?, query: String?) -> Int32 {
        guard let path else {
            print("usage: Cutter --snapshot-emoji-bar <file.png> [query]")
            return 2
        }
        _ = NSApplication.shared

        let items = EmojiCatalog.loadBundled()
        guard !items.isEmpty else {
            print("Failed: bundled emoji catalog could not be loaded")
            return 1
        }
        let engine = EmojiSearchEngine(items: items)
        let semanticIndex = EmojiSemanticIndex()
        _ = semanticIndex.buildSynchronously(items: items)

        let storage = InMemoryEmojiStorage()
        let store = EmojiRecentsStore(storage: storage)
        for sample in ["🚀", "🎉", "🔥", "👍", "☕", "🤯", "🐛", "✅", "🙏"] {
            store.recordUsage(of: sample)
        }

        var environment = EmojiBarModel.Environment()
        environment.canPaste = { true }

        let model = EmojiBarModel(
            engine: engine,
            store: store,
            semanticScorer: { q, tokens in semanticIndex.score(query: q, activeTokens: tokens) },
            environment: environment
        )
        model.prepare()
        if let query, !query.isEmpty {
            model.perform(.type(query))
        }

        let cardCornerRadius = ScreenshotPanelSurface.cornerRadius
        let margin: CGFloat = 24
        let canvasSize = CGSize(
            width: EmojiBarView.size.width + margin * 2,
            height: EmojiBarView.size.height + margin * 2
        )

        let card = EmojiBarSnapshotCard(model: model, cornerRadius: cardCornerRadius, margin: margin)
        let hosting = NSHostingView(rootView: card)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: canvasSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: canvasSize)
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("Failed: could not render off-screen emoji bar")
            return 1
        }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            print("Failed: could not encode PNG")
            return 1
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            let topChars = model.visible.prefix(6).map(\.char).joined(separator: " ")
            print("Wrote \(path): \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) pixels (query: \"\(query ?? "")\", top: \(topChars))")
            return 0
        } catch {
            print("Failed: \(error.localizedDescription)")
            return 1
        }
    }
}

/// Frames `EmojiBarView` inside a rounded Liquid Glass-styled card on a subtle neutral backdrop
/// for off-screen snapshots where macOS's live compositor glass cannot be sampled.
private struct EmojiBarSnapshotCard: View {
    @ObservedObject var model: EmojiBarModel
    let cornerRadius: CGFloat
    let margin: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.19, blue: 0.25),
                    Color(red: 0.11, green: 0.13, blue: 0.18),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            EmojiBarView(model: model, opaqueBackground: false)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.32), radius: 18, x: 0, y: 8)
                .padding(margin)
        }
        .frame(
            width: EmojiBarView.size.width + margin * 2,
            height: EmojiBarView.size.height + margin * 2
        )
        .withoutAnimations()
    }
}
