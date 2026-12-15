import AppKit
import CutterCore
import SwiftUI

/// Compact 540 × 176 pt Liquid Glass semantic emoji search bar.
///
/// Strictly zero animations and sentence-case labels throughout, matching Cutter's
/// panel conventions.
struct EmojiBarView: View {
    @ObservedObject var model: EmojiBarModel
    /// Uses an opaque window-toned card fill when drawn off-screen without Liquid Glass.
    var opaqueBackground = false

    static let size = CGSize(width: 540, height: 176)
    private static let horizontalPadding: CGFloat = 12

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
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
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
            .font(.body)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.quaternary.opacity(0.65)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.query.isEmpty ? "Search emojis by name or vibe" : "Search: \(model.query)")

            Button {
                model.perform(.cycleSkinTone)
            } label: {
                Text(model.skinTone.swatch)
                    .font(.system(size: 15))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.55)))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Skin tone: \(model.skinTone.title) (⌘T)")
            .accessibilityLabel("Skin tone: \(model.skinTone.title)")

            Button {
                model.perform(.openSystemPicker)
            } label: {
                Image(systemName: "face.smiling")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.55)))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Open macOS Emoji & Symbols (⌘E)")
            .accessibilityLabel("Open macOS Emoji & Symbols")
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.top, 10)
        .padding(.bottom, model.isSearching ? 6 : 4)
    }

    // MARK: - Category tabs (empty query)

    private var categoryStrip: some View {
        HStack(spacing: 4) {
            ForEach(EmojiBarModel.CategoryTab.allTabs) { tab in
                let isActive = model.selectedTab == tab
                Button {
                    model.selectTab(tab)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 10.5, weight: isActive ? .semibold : .regular))
                        if tab == .recents {
                            Text(tab.title)
                                .font(.caption2)
                        }
                    }
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .padding(.horizontal, tab == .recents ? 7 : 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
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
        .padding(.bottom, 4)
    }

    // MARK: - Emoji grid

    @ViewBuilder
    private var gridArea: some View {
        if model.visible.isEmpty {
            VStack(spacing: 3) {
                Text("No matching emojis")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Press ⌘E for macOS Emoji & Symbols, or Esc to clear.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: EmojiBarModel.columns)
            let tileHeight: CGFloat = model.isSearching ? 42 : 34
            let emojiFontSize: CGFloat = model.isSearching ? 26 : 22

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(Array(model.visible.enumerated()), id: \.element.id) { index, item in
                            EmojiTile(
                                glyph: model.displayedChar(for: item),
                                name: item.name,
                                shortcutBadge: index < 9 ? "\(index + 1)" : nil,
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
                    .padding(.horizontal, Self.horizontalPadding)
                    .padding(.vertical, 3)
                }
                .onChange(of: model.selectedIndex) { index in
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if let selected = model.selectedItem {
                Text(model.displayedChar(for: selected))
                    .font(.system(size: 16))
                Text(Self.sentenceCase(selected.name))
                    .font(.subheadline)
                    .lineLimit(1)
                if let shortcode = selected.primaryShortcode {
                    Text(shortcode)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("Emoji search")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                keyHint(model.canPaste ? "Insert" : "Copy", keys: "↩")
                keyHint("Quick", keys: "⌘1–9")
                keyHint("System", keys: "⌘E")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, Self.horizontalPadding)
        .frame(height: 32)
    }

    private func keyHint(_ label: String, keys: String) -> some View {
        HStack(spacing: 3) {
            Text(keys)
                .foregroundStyle(.primary.opacity(0.75))
            Text(label)
        }
    }

    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

private struct EmojiTile: View {
    let glyph: String
    let name: String
    let shortcutBadge: String?
    let isSelected: Bool
    let height: CGFloat
    let fontSize: CGFloat

    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Text(glyph)
                .font(.system(size: fontSize))
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)

            if let badge = shortcutBadge, isSelected {
                Text(badge)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(nsColor: .alternateSelectedControlTextColor).opacity(0.85))
                    .padding(.top, 2)
                    .padding(.trailing, 4)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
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
