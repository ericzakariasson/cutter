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

/// What a row says about its entry besides the picture: what the entry is, in a
/// person's terms, and which app it came from. Each entry is read once and each app
/// found once; how much of a link's address is shown depends on the other links listed.
///
/// Everything comes from the entry itself and from this Mac: the app's name and icon
/// are read from the installed app. Nothing is looked up on the network, so a copied
/// link is never sent anywhere to learn its title or its site's icon.
final class ClipboardRowDetails {
    struct App {
        var name: String
        var icon: NSImage?
    }

    /// The user's home folder, shown as `~` in the folder of a copied file.
    var home: String? = NSHomeDirectory()
    /// The name and icon of the app with this bundle identifier, if it is installed.
    var lookUp: (String) -> App? = ClipboardRowDetails.installedApp

    private var shown: [ClipboardEntry.ID] = []
    private var readings: [ClipboardEntry.ID: [ClipboardSummary]] = [:]
    private var summaries: [ClipboardEntry.ID: ClipboardSummary] = [:]
    private var apps: [String: App?] = [:]

    /// The entries of the list the rows are in. Links among them that would read the
    /// same say more of their addresses, until they differ.
    ///
    /// Each entry is read once, however often the list changes; what is kept is for
    /// the entries shown and no others.
    func show(_ entries: [ClipboardEntry]) {
        let ids = entries.map(\.id)
        guard ids != shown else {
            return
        }
        shown = ids
        var kept: [ClipboardEntry.ID: [ClipboardSummary]] = [:]
        for entry in entries {
            kept[entry.id] = readings[entry.id] ?? ClipboardSummary.readings(of: entry, home: home)
        }
        readings = kept
        let told = ClipboardSummary.tellingApart(entries.map { kept[$0.id] ?? [] })
        summaries = Dictionary(zip(ids, told), uniquingKeysWith: { first, _ in first })
    }

    /// An entry that is not in the list shown is described on its own.
    func summary(for entry: ClipboardEntry) -> ClipboardSummary {
        summaries[entry.id] ?? ClipboardSummary(entry, home: home)
    }

    func app(for entry: ClipboardEntry) -> App? {
        guard let source = entry.source else {
            return nil
        }
        if let known = apps[source] {
            return known
        }
        let app = lookUp(source)
        apps[source] = app
        return app
    }

    static func installedApp(_ bundleIdentifier: String) -> App? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") {
            name.removeLast(4)
        }
        return App(name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
    }

    /// The row's two lines: what it is, then its kind, where it came from and its age.
    func text(for entry: ClipboardEntry, now: Date) -> (title: String, detail: String) {
        let summary = summary(for: entry)
        var kind = summary.kind
        if summary.flavor == .picture, let data = entry.image?.data, let size = ClipboardThumbnails.pixelSize(of: data) {
            kind = "\(size.width) × \(size.height) pixels"
        }
        let parts = [kind, app(for: entry)?.name, Self.age(of: entry.date, now: now)].compactMap { $0 }
        return (summary.title, parts.joined(separator: " · "))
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

/// The contents of the clipboard-history panel: what was copied, newest first, one row
/// each. The panel's surface, glass or blur, is the same as the screenshots panel's.
struct ClipboardHistoryView: View {
    @ObservedObject var model: ClipboardPanelModel
    let thumbnails: ClipboardThumbnails
    var details = ClipboardRowDetails()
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
        .withoutAnimations()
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
        details.show(model.entries)
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(model.entries) { entry in
                        ClipboardRow(
                            entry: entry,
                            isSelected: model.selectedID == entry.id,
                            thumbnails: thumbnails,
                            details: details,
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
                    proxy.scrollTo(selected)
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

/// One entry: a picture that says what kind of thing it is, with the icon of the app it
/// came from at its corner; a title in a person's terms; and below that its kind, the
/// app's name and how long ago it was copied.
private struct ClipboardRow: View {
    let entry: ClipboardEntry
    let isSelected: Bool
    let thumbnails: ClipboardThumbnails
    let details: ClipboardRowDetails
    let now: Date

    @State private var image: NSImage?
    @State private var isHovered = false

    var body: some View {
        let summary = details.summary(for: entry)
        let text = details.text(for: entry, now: now)
        return HStack(spacing: 12) {
            picture(for: summary.flavor)
                .frame(width: ClipboardHistoryView.pictureSize, height: ClipboardHistoryView.pictureSize)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = details.app(for: entry)?.icon {
                        // Which app it was copied in.
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 20, height: 20)
                            .offset(x: 7, y: 6)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title)
                    .font(.body)
                    // An address is cut in the middle, so that both the site and the end
                    // of it stay; other text runs on to a second line.
                    .lineLimit(summary.flavor == .link ? 1 : 2)
                    .truncationMode(summary.flavor == .link ? .middle : .tail)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                Text(text.detail)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8) : Color.secondary)
            }
            .padding(.leading, 4)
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
        .accessibilityLabel("\(text.title), \(text.detail)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func picture(for flavor: ClipboardSummary.Flavor) -> some View {
        switch flavor {
        case .picture:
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
                tile("photo", tint: .purple)
            }
        case .files:
            if let file = entry.fileURLs.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                tile("doc", tint: .gray)
            }
        case .color(let color):
            // The colour itself.
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 1)
                )
                .padding(2)
        case .link:
            tile("link", tint: .blue)
        case .text:
            tile("text.alignleft", tint: .gray)
        }
    }

    /// A symbol for the kind on a tile of the kind's colour.
    private func tile(_ symbol: String, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(isSelected ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(tint.opacity(0.16)))
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : tint)
            )
            .padding(2)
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
}
