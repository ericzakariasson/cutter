import AppKit
import CutterCore
import ImageIO
import SwiftUI

/// One entry shown in full, in place of the list: the whole of a text, a picture at a
/// size that fills the panel, every file of a copy of files.
///
/// It is made when it is asked for and let go of when it closes. Nothing of it is
/// kept with the entry.
struct ClipboardPreview {
    enum Content: Equatable {
        /// Text, in a typeface with characters of one width if it reads as code. The
        /// note says how much is shown when that is not all of it.
        case text(String, isCode: Bool, note: String?)
        case picture
        /// The files' paths, one to a line.
        case files([String])
        case color(ClipboardColor, written: String)
    }

    /// How much of a text is shown: the first megabyte, which is some hundreds of
    /// pages. A longer text says that it goes on.
    static let textBytes = 1_000_000
    /// The longest side of the picture shown, in pixels: twice the panel's width, for
    /// Retina screens.
    static let pictureSide = 2 * Int(ClipboardHistoryView.size.width)

    let id: ClipboardEntry.ID
    /// The row's title and its kind, above what is shown.
    let title: String
    let kind: String
    let content: Content
    /// Whether a picture belongs to it, which is read apart from the rest.
    let needsPicture: Bool
    var picture: NSImage?
    /// Whether all of the text shown is selected, as after ⌘A. Text only.
    var textIsSelected = false

    init(_ entry: ClipboardEntry, row: ClipboardRowDetails.Row) {
        id = entry.id
        title = row.title
        kind = [row.kind, row.app?.name].compactMap { $0 }.joined(separator: " · ")
        switch row.summary.flavor {
        case .picture:
            content = .picture
            needsPicture = true
        case .files:
            content = .files(entry.fileURLs.map { ClipboardPreview.shown($0.path) })
            // A copied picture file can bring the picture itself along.
            needsPicture = entry.image != nil
        case .color(let color):
            content = .color(color, written: row.title)
            needsPicture = false
        case .link, .text:
            let (text, isWhole) = entry.textPrefix(maxBytes: Self.textBytes)
            var shown = text
            // A link copied by its name: the address it leads to, below the name.
            if isWhole, let address = entry.string(of: ClipboardRules.url), !address.isEmpty, address != text {
                shown += "\n\n" + address
            }
            let all = entry.items.reduce(0) { $0 + ($1.first { $0.type == ClipboardRules.plainText }?.data.count ?? 0) }
            let note = isWhole ? nil : "The first \(ClipboardRecorder.size(Self.textBytes)) of \(ClipboardRecorder.size(all)) is shown."
            content = .text(shown, isCode: row.summary.flavor == .text && ClipboardCode.looksLikeCode(text), note: note)
            needsPicture = false
        }
    }

    /// A path with the home folder as `~`.
    static func shown(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == home {
            return "~"
        }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The picture scaled to what the panel can show. Safe to call from any thread.
    static func picture(of data: Data) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pictureSide,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

/// Moves what the preview shows by pages, for the keyboard: the text view does not
/// have the keyboard, the panel does.
final class ClipboardPreviewScroller {
    weak var scrollView: NSScrollView?

    /// Down when positive. Stops at either end.
    func scroll(pages: Int) {
        guard let scrollView, let document = scrollView.documentView else {
            return
        }
        let clip = scrollView.contentView
        let target = Self.offset(
            from: clip.bounds.origin.y, pages: pages, pageHeight: clip.bounds.height, contentHeight: document.frame.height
        )
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    /// A page is nine tenths of what shows, so that a line or two carry over.
    static func offset(from current: CGFloat, pages: Int, pageHeight: CGFloat, contentHeight: CGFloat) -> CGFloat {
        let last = max(contentHeight - pageHeight, 0)
        return min(max(current + CGFloat(pages) * pageHeight * 0.9, 0), last)
    }
}

/// The preview as it is drawn, filling the place of the list.
struct ClipboardPreviewView: View {
    let preview: ClipboardPreview
    /// The row's small picture, shown until the larger one has been read.
    let thumbnail: NSImage?
    let scroller: ClipboardPreviewScroller

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(preview.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(preview.kind)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 10)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of \(preview.title)")
    }

    @ViewBuilder private var content: some View {
        switch preview.content {
        case .text(let text, let isCode, let note):
            VStack(spacing: 0) {
                ClipboardPreviewText(text: text, isCode: isCode, isSelected: preview.textIsSelected, scroller: scroller)
                if let note {
                    Divider()
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }
        case .picture:
            picture
                .padding(16)
        case .files(let paths):
            VStack(spacing: 0) {
                ClipboardPreviewText(text: paths.joined(separator: "\n"), isCode: false, scroller: scroller)
                    .frame(maxHeight: preview.needsPicture ? 110 : .infinity)
                if preview.needsPicture {
                    Divider()
                    picture
                        .padding(16)
                }
            }
        case .color(let color, let written):
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 1)
                    )
                    .frame(width: 220, height: 160)
                Text(written)
                    .font(.system(.title3, design: .monospaced))
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let image = preview.picture ?? thumbnail {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Image(systemName: "photo")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Text of any length, scrolled. AppKit's text view lays out only what shows, which a
/// long text needs.
///
/// The text view never has the keyboard, the panel does, so it cannot hold a selection
/// of its own. All of the text being selected is shown the way a selection looks: the
/// system's selection colour behind every character.
struct ClipboardPreviewText: NSViewRepresentable {
    let text: String
    let isCode: Bool
    var isSelected = false
    let scroller: ClipboardPreviewScroller

    final class Coordinator {
        var showsSelection = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        if let view = scrollView.documentView as? NSTextView {
            view.isEditable = false
            // The panel's keys act on the entry; nothing in the preview is selected.
            view.isSelectable = false
            view.drawsBackground = false
            view.textContainerInset = NSSize(width: 17, height: 12)
            view.textColor = .labelColor
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        scroller.scrollView = scrollView
        guard let view = scrollView.documentView as? NSTextView else {
            return
        }
        let font = Self.font(isCode: isCode)
        if view.font != font {
            view.font = font
        }
        if view.string != text {
            view.string = text
            view.textColor = .labelColor
            context.coordinator.showsSelection = false
            // Another entry begins at its beginning.
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if context.coordinator.showsSelection != isSelected, let storage = view.textStorage {
            context.coordinator.showsSelection = isSelected
            Self.show(selection: isSelected, in: storage)
        }
    }

    /// Colours every character as selected text is coloured, or takes that off again.
    static func show(selection: Bool, in storage: NSTextStorage) {
        let all = NSRange(location: 0, length: storage.length)
        if selection {
            storage.addAttribute(.backgroundColor, value: NSColor.selectedTextBackgroundColor, range: all)
        } else {
            storage.removeAttribute(.backgroundColor, range: all)
        }
    }

    static func font(isCode: Bool) -> NSFont {
        isCode ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
    }
}
