import AppKit
import CutterCore
import ImageIO
import SwiftUI

/// Small versions of the pictures in the history, made off the main thread and kept
/// while their entries are.
final class ClipboardThumbnails {
    private let cache = NSCache<NSString, NSImage>()

    /// Longest side in pixels: twice the row's picture, for Retina screens.
    static let pixelSize = 2 * Int(ClipboardHistoryView.pictureSize)

    func cached(_ entry: ClipboardEntry) -> NSImage? {
        cache.object(forKey: entry.id.uuidString as NSString)
    }

    /// Scales the entry's picture down. Safe to call from any thread.
    func load(_ entry: ClipboardEntry) -> NSImage? {
        if let image = cached(entry) {
            return image
        }
        guard let data = entry.image?.data, let image = Self.thumbnail(of: data) else {
            return nil
        }
        cache.setObject(image, forKey: entry.id.uuidString as NSString)
        return image
    }

    func forgetEverything() {
        cache.removeAllObjects()
    }

    static func thumbnail(of data: Data) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Width and height in pixels, read from the picture's header.
    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            return nil
        }
        return (width, height)
    }
}

/// The contents of the clipboard-history panel: what was copied, newest first, one row
/// each. The panel's surface, glass or blur, is the same as the screenshots panel's.
struct ClipboardHistoryView: View {
    @ObservedObject var model: ClipboardPanelModel
    let thumbnails: ClipboardThumbnails
    /// A plain background for drawing the view off-screen, where the panel's surface is
    /// not available.
    var opaqueBackground = false
    /// The moment the rows' ages are counted from. Set when the panel opens.
    var now = Date()

    static let size = CGSize(width: 680, height: 540)
    static let pictureSize: CGFloat = 40
    private static let padding: CGFloat = 22

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(opaqueBackground ? Color(nsColor: .windowBackgroundColor) : Color.clear)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Clipboard History")
                .font(.headline)
            Spacer()
            if model.recorder.access != .allowed {
                Label(Self.notRecordingLabel(notKept: model.recorder.copiesNotRead), systemImage: "pause.circle")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .help("macOS is not letting Cutter read the clipboard. See System Settings > Privacy & Security > Paste from Other Apps.")
            } else {
                Text("Kept until Cutter quits")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .help("The history is in memory only. Nothing of it is written to disk.")
            }
        }
        .padding(.horizontal, Self.padding)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .list:
            list
        case .empty:
            UnavailableMessage(
                symbol: "list.clipboard",
                title: "Nothing Copied Yet",
                detail: "What you copy while Cutter runs shows up here, newest first. It is kept in memory only and is gone when Cutter quits. Copies that a password manager marks as secret are never kept."
            )
        case .needsToAsk:
            UnavailableMessage(
                symbol: "hand.raised",
                title: "macOS Asks Before Cutter May Read the Clipboard",
                detail: "Cutter has read nothing you copied. Press Return and macOS asks whether it may. After that Cutter is listed under System Settings > Privacy & Security > Paste from Other Apps, where it can be allowed for good.",
                actionTitle: "Ask macOS"
            ) {
                model.askMacOS()
            }
        case .needsSetting:
            UnavailableMessage(
                symbol: "hand.raised",
                title: "Allow Cutter to Read the Clipboard",
                detail: "macOS is set to ask each time Cutter reads what you copied, so Cutter keeps no history. To keep one, allow Cutter under System Settings > Privacy & Security > Paste from Other Apps. Cutter may have to be quit and opened again afterwards.",
                actionTitle: "Open Privacy & Security…"
            ) {
                model.openPrivacySettings()
            }
        case .denied:
            UnavailableMessage(
                symbol: "lock",
                title: "Cutter May Not Read the Clipboard",
                detail: "Reading the clipboard is switched off for Cutter under System Settings > Privacy & Security > Paste from Other Apps, so Cutter keeps no history. Cutter may have to be quit and opened again after a change.",
                actionTitle: "Open Privacy & Security…"
            ) {
                model.openPrivacySettings()
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(model.entries) { entry in
                        ClipboardRow(
                            entry: entry,
                            isSelected: model.selectedID == entry.id,
                            thumbnails: thumbnails,
                            now: now
                        )
                        .id(entry.id)
                        // A click pastes, as Return does for the selected row.
                        .onTapGesture {
                            model.selectedID = entry.id
                            model.paste(entry)
                        }
                        .contextMenu {
                            Button(model.canPaste ? "Paste" : "Copy") { model.paste(entry) }
                            if model.canPaste {
                                Button("Copy") { model.copy(entry) }
                            }
                            Button("Remove") {
                                model.selectedID = entry.id
                                model.perform(.remove)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: model.selectedID) { selected in
                if let selected {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(selected)
                    }
                }
            }
        }
    }

    /// What to do with the selected entry, as ordinary buttons with their keys beside
    /// the titles, and the way to empty the history.
    private var footer: some View {
        HStack(spacing: 8) {
            if model.canPaste {
                actionButton("Paste", keys: "↩", help: "Paste into the app you are in") { model.perform(.paste) }
                actionButton("Copy", keys: "⌘C", help: "Put it on the clipboard without pasting") { model.perform(.copy) }
            } else {
                // Pasting into another app takes Accessibility access.
                actionButton("Copy", keys: "↩", help: "Put it on the clipboard. Pasting for you takes Accessibility access.") { model.perform(.paste) }
            }
            actionButton("Remove", keys: "⌫", help: "Take it out of the history") { model.perform(.remove) }
            Spacer()
            if model.content == .list {
                Text(Self.countLabel(model.entries.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                model.perform(.clear)
            } label: {
                HStack(spacing: 6) {
                    Text("Clear History")
                    Text("⇧⌘⌫")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .focusable(false)
            .disabled(model.entries.isEmpty)
            .help("Forget everything in the history")
        }
        .padding(.horizontal, Self.padding)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    static func notRecordingLabel(notKept: Int) -> String {
        switch notKept {
        case 0: return "Not recording"
        case 1: return "Not recording · 1 copy not kept"
        default: return "Not recording · \(notKept) copies not kept"
        }
    }

    static func countLabel(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    private func actionButton(_ title: String, keys: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Text(keys)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        // The panel's keys act on the selection; the buttons are for the mouse.
        .focusable(false)
        .disabled(model.selectedEntry == nil)
        .help(help)
    }
}

/// One entry: a picture or symbol for what it is, the start of it, and when it was copied.
private struct ClipboardRow: View {
    let entry: ClipboardEntry
    let isSelected: Bool
    let thumbnails: ClipboardThumbnails
    let now: Date

    @State private var image: NSImage?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            picture
                .frame(width: ClipboardHistoryView.pictureSize, height: ClipboardHistoryView.pictureSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(for: entry))
                    .font(.body)
                    .lineLimit(2)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                Text(Self.detail(for: entry, now: now))
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8) : Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) : AnyShapeStyle(.quaternary))
                .opacity(isSelected ? 1 : (isHovered ? 0.6 : 0))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onAppear(perform: loadThumbnail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.title(for: entry)), \(Self.detail(for: entry, now: now))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder private var picture: some View {
        switch entry.kind {
        case .image:
            if let image = thumbnails.cached(entry) ?? image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 0.5)
                    )
            } else {
                symbol("photo")
            }
        case .files:
            if let file = entry.fileURLs.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                symbol("doc")
            }
        case .text:
            symbol("text.alignleft")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20))
            .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.secondary)
    }

    private func loadThumbnail() {
        guard entry.kind == .image, image == nil else {
            return
        }
        let store = thumbnails
        let entry = self.entry
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = store.load(entry)
            DispatchQueue.main.async {
                image = loaded
            }
        }
    }

    /// The start of the text, the file's name, or what the picture is.
    static func title(for entry: ClipboardEntry) -> String {
        switch entry.kind {
        case .text:
            let preview = entry.textPreview()
            return preview.isEmpty ? "Blank text" : preview
        case .image:
            return "Picture"
        case .files:
            let files = entry.fileURLs
            switch files.count {
            case 0: return "File"
            case 1: return files[0].lastPathComponent
            default: return "\(files.count) files: " + files.map(\.lastPathComponent).joined(separator: ", ")
            }
        }
    }

    /// How much of it there is, and how long ago it was copied.
    static func detail(for entry: ClipboardEntry, now: Date) -> String {
        let what: String
        switch entry.kind {
        case .text:
            let count = entry.text?.count ?? 0
            what = count == 1 ? "1 character" : "\(count) characters"
        case .image:
            if let data = entry.image?.data, let size = ClipboardThumbnails.pixelSize(of: data) {
                what = "\(size.width) × \(size.height) pixels"
            } else {
                what = ClipboardRecorder.size(entry.byteCount)
            }
        case .files:
            let files = entry.fileURLs
            if files.count == 1, let file = files.first {
                what = (file.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            } else {
                what = "Files"
            }
        }
        return "\(what) · \(age(of: entry.date, now: now))"
    }

    static func age(of date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<10: return "just now"
        case ..<60: return "\(Int(seconds)) seconds ago"
        case ..<120: return "1 minute ago"
        case ..<3600: return "\(Int(seconds / 60)) minutes ago"
        case ..<7200: return "1 hour ago"
        case ..<86400: return "\(Int(seconds / 3600)) hours ago"
        default: return "\(Int(seconds / 86400)) days ago"
        }
    }
}

extension ClipboardHistoryView {
    /// The row's two lines, for tests.
    static func rowText(for entry: ClipboardEntry, now: Date) -> (title: String, detail: String) {
        (ClipboardRow.title(for: entry), ClipboardRow.detail(for: entry, now: now))
    }
}
