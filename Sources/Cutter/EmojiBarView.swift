import AppKit
import CutterCore
import SwiftUI

/// Enlarged 680 × 344 pt Liquid Glass semantic emoji search bar.
///
/// Strictly zero animations and sentence-case labels throughout, matching Cutter's
/// panel scale and conventions.
struct EmojiBarView: View {
    @ObservedObject var model: EmojiBarModel
    /// Uses an opaque window-toned card fill when drawn off-screen without Liquid Glass.
    var opaqueBackground = false

    static let size = CGSize(width: 680, height: 368)
    private static let horizontalPadding: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if !model.isSearching {
                categoryStrip
            }
            gridArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(opaqueBackground ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .withoutAnimations()
    }

    // MARK: - Search header

    private var searchHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                if model.query.isEmpty {
                    Text("Search emojis by name or vibe")
                        .foregroundStyle(.tertiary)
                } else if model.queryIsSelected {
                    Text(model.query)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(Color(nsColor: .selectedTextColor))
                        .background(Color(nsColor: .selectedTextBackgroundColor))
                } else {
                    (Text(model.query) + Text("▏").foregroundColor(.accentColor))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 17))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.quaternary.opacity(0.65)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.query.isEmpty ? "Search emojis by name or vibe" : "Search: \(model.query)")

            Button {
                model.cycleSkinTone()
            } label: {
                Text(model.skinTone.swatch)
                    .font(.system(size: 20))
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.55)))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Skin tone: \(model.skinTone.title)")
            .accessibilityLabel("Skin tone: \(model.skinTone.title)")
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.top, 14)
        .padding(.bottom, model.isSearching ? 8 : 6)
    }

    // MARK: - Category tabs (empty query)

    private var categoryStrip: some View {
        HStack(spacing: 6) {
            ForEach(EmojiBarModel.CategoryTab.allTabs) { tab in
                let isActive = model.selectedTab == tab
                Button {
                    model.selectTab(tab)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                        if tab == .recents {
                            Text(tab.title)
                                .font(.subheadline)
                        }
                    }
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .padding(.horizontal, tab == .recents ? 10 : 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isActive ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(tab.title)
                .accessibilityLabel(tab.title)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, 6)
    }

    // MARK: - Emoji grid

    @ViewBuilder
    private var gridArea: some View {
        if model.visible.isEmpty {
            VStack(spacing: 6) {
                Text("No matching emojis")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Try another word, or press Esc to clear.")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: EmojiBarModel.columns)
            let rowSpacing: CGFloat = model.isSearching ? 6 : 5
            let tileHeight: CGFloat = model.isSearching ? 58 : 52
            let emojiFontSize: CGFloat = model.isSearching ? 34 : 30

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: rowSpacing) {
                        ForEach(Array(model.visible.enumerated()), id: \.element.id) { index, item in
                            EmojiTile(
                                glyph: model.displayedChar(for: item),
                                name: item.name,
                                isSelected: index == model.selectedIndex,
                                height: tileHeight,
                                fontSize: emojiFontSize
                            )
                            .id(index)
                            .onTapGesture {
                                model.selectedIndex = index
                                model.insert(item)
                            }
                            .contextMenu {
                                Button(model.canPaste ? "Insert" : "Copy") { model.insert(item) }
                                if model.canPaste {
                                    Button("Copy") { model.copy(item) }
                                }
                                if item.supportsSkinTone {
                                    Divider()
                                    ForEach(EmojiSkinTone.allCases) { tone in
                                        Button("\(tone.swatch) \(tone.title)") {
                                            model.setSkinTone(tone)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .id("\(model.query)|\(model.selectedTab.id)")
                    .padding(.horizontal, Self.horizontalPadding)
                    .padding(.vertical, 6)
                }
                .onChange(of: model.selectedIndex) { index in
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if let selected = model.selectedItem {
                Text(model.displayedChar(for: selected))
                    .font(.system(size: 20))
                Text(Self.sentenceCase(selected.name))
                    .font(.body)
                    .lineLimit(1)
                if let shortcode = selected.primaryShortcode {
                    Text(shortcode)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("Emoji search")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 10)
            if model.isSearching, !model.visible.isEmpty {
                Text(Self.matchCountLabel(model.visible.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 12) {
                keyHint(model.canPaste ? "Insert" : "Copy", keys: "↩")
                if model.canPaste {
                    keyHint("Copy", keys: "⌥↩")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .frame(height: 40)
    }

    private func keyHint(_ label: String, keys: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .foregroundStyle(.primary.opacity(0.75))
            Text(label)
        }
    }

    static func matchCountLabel(_ count: Int) -> String {
        count == 1 ? "1 match" : "\(count) matches"
    }

    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

private struct EmojiTile: View {
    let glyph: String
    let name: String
    let isSelected: Bool
    let height: CGFloat
    let fontSize: CGFloat

    @State private var isHovered = false

    var body: some View {
        EmojiGlyphView(glyph: glyph, fontSize: fontSize)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) : AnyShapeStyle(.quaternary))
                    .opacity(isSelected ? 1 : (isHovered ? 0.65 : 0))
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .help(EmojiBarView.sentenceCase(name))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(EmojiBarView.sentenceCase(name))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Draws a single Apple Color Emoji centered using CoreText/AppKit string drawing with generous
/// bounds so wide glyphs (`🚢`, `🫡`, `🤌`) never clip at SwiftUI `Text` advance edges.
private struct EmojiGlyphView: View {
    let glyph: String
    let fontSize: CGFloat

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()

    var body: some View {
        let side = ceil(fontSize * 1.45)
        Image(nsImage: Self.cachedImage(glyph: glyph, fontSize: fontSize, side: side))
            .interpolation(.high)
            .frame(width: side, height: side)
    }

    private static func cachedImage(glyph: String, fontSize: CGFloat, side: CGFloat) -> NSImage {
        let key = "\(glyph)|\(Int(fontSize))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let font = NSFont.systemFont(ofSize: fontSize)
            let attributes: [NSAttributedString.Key: Any] = [.font: font]
            let attributed = NSAttributedString(string: glyph, attributes: attributes)
            let size = attributed.size()
            let origin = NSPoint(
                x: ((rect.width - size.width) / 2).rounded(.toNearestOrAwayFromZero),
                y: ((rect.height - size.height) / 2).rounded(.toNearestOrAwayFromZero)
            )
            attributed.draw(at: origin)
            return true
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
