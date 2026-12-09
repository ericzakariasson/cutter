import AppKit
import CutterCore
import ImageIO
import SwiftUI

/// Small versions of the pictures in the history, made off the main thread and kept
/// for exactly as long as their entries are: when an entry leaves the history, its
/// small picture goes with it.
final class ClipboardThumbnails {
    private let lock = NSLock()
    private var pictures: [ClipboardEntry.ID: NSImage] = [:]
    /// Entries let go of while a picture was being made somewhere. A picture that
    /// arrives for one of them is not kept.
    private var forgotten: Set<ClipboardEntry.ID> = []
    /// The entries a picture is being made for right now, and how many times over.
    private var beingMade: [ClipboardEntry.ID: Int] = [:]

    /// Longest side in pixels: twice the row's picture, for Retina screens.
    static let pixelSize = 2 * Int(ClipboardHistoryView.pictureSize)

    /// How many small pictures are kept.
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return pictures.count
    }

    func cached(_ entry: ClipboardEntry) -> NSImage? {
        lock.lock()
        defer { lock.unlock() }
        return pictures[entry.id]
    }

    /// Scales the entry's picture down. Safe to call from any thread. `make` is the
    /// scaling itself, which tests replace to say what happens while it runs.
    func load(_ entry: ClipboardEntry, make: (Data) -> NSImage? = ClipboardThumbnails.thumbnail(of:)) -> NSImage? {
        lock.lock()
        if let image = pictures[entry.id] {
            lock.unlock()
            return image
        }
        beingMade[entry.id, default: 0] += 1
        lock.unlock()

        let image = entry.image.flatMap { make($0.data) }

        lock.lock()
        defer { lock.unlock() }
        let wasForgotten = forgotten.contains(entry.id)
        beingMade[entry.id] = (beingMade[entry.id] ?? 1) > 1 ? (beingMade[entry.id] ?? 1) - 1 : nil
        if beingMade.isEmpty {
            forgotten.removeAll()
        }
        guard let image, !wasForgotten else {
            return nil
        }
        pictures[entry.id] = image
        return image
    }

    /// These entries have left the history.
    func forget(_ ids: [ClipboardEntry.ID]) {
        lock.lock()
        defer { lock.unlock() }
        ids.forEach { pictures[$0] = nil }
        forgotten.formUnion(ids.filter { beingMade[$0] != nil })
    }

    func forgetEverything() {
        lock.lock()
        defer { lock.unlock() }
        // Also the pictures on their way, which are not among those kept yet.
        forgotten.formUnion(beingMade.keys)
        pictures.removeAll()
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
/// person's terms, and which app it came from. All of it is worked out when the
/// history changes, outside of drawing, and kept for the entries in the history and no
/// others; how much of a link's address is shown depends on the other links listed.
///
/// Everything comes from the entry itself and from this Mac: the app's name and icon
/// are read from the installed app. Nothing is looked up on the network, so a copied
/// link is never sent anywhere to learn its title or its site's icon.
final class ClipboardRowDetails {
    struct App {
        var name: String
        var icon: NSImage?
    }

    /// One row, ready to draw.
    struct Row {
        var summary: ClipboardSummary
        var title: String
        /// The kind, or for a picture its size.
        var kind: String
        var app: App?
        /// The icon of the first file of a copy of files.
        var fileIcon: NSImage?
        /// What typing is matched against, folded: what the entry holds and the name
        /// of the app it came from.
        var searchText: String
    }

    /// The user's home folder, shown as `~` in the folder of a copied file. Used for an
    /// entry whose facts were not handed in.
    var home: String? = NSHomeDirectory()
    /// The name and icon of the app with this bundle identifier, if it is installed.
    var lookUp: (String) -> App? = ClipboardRowDetails.installedApp
    var iconOfFile: (URL) -> NSImage? = { NSWorkspace.shared.icon(forFile: $0.path) }

    private var shown: [Shown] = []
    private var kept: [ClipboardEntry.ID: Kept] = [:]
    private var rows: [ClipboardEntry.ID: Row] = [:]
    private var apps: [String: App?] = [:]

    /// What of an entry a row depends on. Its date and whether it is pinned are not
    /// among it: the row reads those from the entry.
    private struct Shown: Equatable {
        var id: ClipboardEntry.ID
        var source: String?
        var isHidden: Bool
    }

    /// What is kept of an entry on its own, whatever else is in the history.
    private struct Kept {
        var facts: ClipboardFacts
        var fileIcon: NSImage?
        /// Whether this was worked out for the entry hidden. What is kept for one
        /// state is never used for the other.
        var isHidden: Bool
    }

    /// How many entries something is kept for, and how many apps.
    var counts: (entries: Int, apps: Int) {
        (kept.count, apps.count)
    }

    /// The entries of the history. Links among them that would read the same say more
    /// of their addresses, until they differ.
    ///
    /// `facts` is what the recorder worked out of each entry when it took it in; an
    /// entry without is read here, once. What is kept afterwards is for these entries
    /// and the apps they came from, and for nothing that is no longer among them.
    func show(_ entries: [ClipboardEntry], facts: [ClipboardEntry.ID: ClipboardFacts] = [:]) {
        let now = entries.map { Shown(id: $0.id, source: $0.source, isHidden: $0.isHidden) }
        guard now != shown else {
            return
        }
        shown = now

        var next: [ClipboardEntry.ID: Kept] = [:]
        for entry in entries {
            if let known = kept[entry.id], known.isHidden == entry.isHidden {
                next[entry.id] = known
            } else {
                next[entry.id] = keep(entry, facts: facts[entry.id] ?? ClipboardFacts.make(entry, home: home))
            }
        }
        kept = next
        let sources = Set(entries.compactMap(\.source))
        apps = apps.filter { sources.contains($0.key) }

        let told = ClipboardSummary.tellingApart(entries.map { next[$0.id]?.facts.digest.readings ?? [] })
        rows = [:]
        for (entry, summary) in zip(entries, told) {
            if let kept = next[entry.id] {
                rows[entry.id] = row(summary: summary, kept: kept, app: app(for: entry))
            }
        }
    }

    private func keep(_ entry: ClipboardEntry, facts: ClipboardFacts) -> Kept {
        // What was worked out for an entry in another state than it is in now is not
        // used: the entry is read again here. That does not happen in the app, where
        // the recorder hands over facts made for the state it then sets.
        let isCurrent = (facts.digest.readings.first?.flavor == .hidden) == entry.isHidden
        let facts = isCurrent ? facts : ClipboardFacts.make(entry, home: home)
        // A hidden entry shows a lock, not the icon of its file.
        let fileIcon = entry.kind == .files && !entry.isHidden ? entry.fileURLs.first.flatMap(iconOfFile) : nil
        return Kept(facts: facts, fileIcon: fileIcon, isHidden: entry.isHidden)
    }

    private func row(summary: ClipboardSummary, kept: Kept, app: App?) -> Row {
        var kind = summary.kind
        if summary.flavor == .picture, let size = kept.facts.pixelSize {
            kind = "\(size.width) × \(size.height) pixels"
        }
        // The entry's own text, then the app's name on a line of its own.
        let searchText = kept.facts.digest.searchText + (app.map { "\n" + ClipboardSearch.fold($0.name) } ?? "")
        return Row(summary: summary, title: summary.title, kind: kind, app: app, fileIcon: kept.fileIcon, searchText: searchText)
    }

    /// Lets go of everything.
    func forgetEverything() {
        shown = []
        kept = [:]
        rows = [:]
        apps = [:]
    }

    /// The row of an entry. For one that is not in the history as last shown, the row
    /// is made on the spot and nothing of it is kept.
    func row(for entry: ClipboardEntry) -> Row {
        if let row = rows[entry.id] {
            return row
        }
        let kept = keep(entry, facts: ClipboardFacts.make(entry, home: home))
        let app = entry.source.flatMap { apps[$0] ?? lookUp($0) }
        return row(summary: kept.facts.digest.readings[0], kept: kept, app: app)
    }

    func summary(for entry: ClipboardEntry) -> ClipboardSummary {
        row(for: entry).summary
    }

    /// Whether the entry holds every one of these words, which are folded already.
    func matches(_ entry: ClipboardEntry, words: [String]) -> Bool {
        ClipboardSearch.matches(row(for: entry).searchText, words: words)
    }

    /// The app an entry came from. Each app is looked up once.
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
        let row = row(for: entry)
        let parts = [row.kind, row.app?.name, Self.age(of: entry.date, now: now)].compactMap { $0 }
        return (row.title, parts.joined(separator: " · "))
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

/// The contents of the clipboard-history panel: what was copied, one row each, pinned
/// entries first and then the newest first. The panel's surface, glass or blur, is the
/// same as the screenshots panel's.
struct ClipboardHistoryView: View {
    @ObservedObject var model: ClipboardPanelModel
    let thumbnails: ClipboardThumbnails
    var scroller = ClipboardPreviewScroller()
    /// A plain background for drawing the view off-screen, where the panel's surface is
    /// not available.
    var opaqueBackground = false
    /// The moment the rows' ages are counted from. Set when the panel opens.
    var now = Date()

    static let size = CGSize(width: 680, height: 540)
    static let pictureSize: CGFloat = 40
    private static let padding: CGFloat = 22
    /// From the panel's edge to the filter line and to the rows.
    private static let edge: CGFloat = 12

    /// The filter line, the list or what stands in for it, and the buttons. The panel
    /// has no title: it is opened by its own shortcut and shows what it is.
    var body: some View {
        VStack(spacing: 0) {
            // Where there is no list there is nothing to filter, and nothing above the
            // message that fills the panel: no line and no rule.
            if model.content == .list {
                filter
                if model.recorder.access != .allowed {
                    notRecording
                }
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(opaqueBackground ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .withoutAnimations()
    }

    /// Shown only while entries are listed and macOS has stopped letting Cutter read
    /// the clipboard: without it the list would look as if it were still growing.
    private var notRecording: some View {
        Label(Self.notRecordingLabel(notKept: model.recorder.copiesNotRead), systemImage: "pause.circle")
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.padding)
            .padding(.bottom, 9)
            .help("macOS is not letting Cutter read the clipboard. See System Settings > Privacy & Security > Paste from Other Apps.")
    }

    /// What was typed, where a search field would be. There is no field to click into:
    /// typing anywhere in the panel lands here.
    private var filter: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            if model.query.isEmpty {
                Text("Type to filter")
                    .foregroundStyle(.tertiary)
            } else if model.queryIsSelected {
                // All of it selected, as ⌘A leaves a text field: the system's selection
                // colour behind the text, and no mark where typing goes on.
                Text(model.query)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(Color(nsColor: .selectedTextColor))
                    .background(Color(nsColor: .selectedTextBackgroundColor))
            } else {
                // The space typed last shows as room before the mark where typing goes on.
                (Text(model.query) + Text("▏").foregroundColor(.accentColor))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .font(.body)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.quaternary.opacity(0.6)))
        // The same room above it and beside it, since it is the first thing in the panel.
        .padding(.horizontal, Self.edge)
        .padding(.top, Self.edge)
        .padding(.bottom, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.query.isEmpty ? "Filter: type to filter" : "Filter: \(model.query)\(model.queryIsSelected ? ", selected" : "")")
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .list:
            if let preview = model.preview {
                ClipboardPreviewView(
                    preview: preview, thumbnail: model.selectedEntry.flatMap(thumbnails.cached), scroller: scroller,
                    toggleReveal: { model.perform(.toggleReveal) }
                )
            } else if model.visible.isEmpty {
                UnavailableMessage(
                    symbol: "magnifyingglass",
                    title: "No Matches",
                    detail: "Nothing in the history holds all of what you typed. Backspace takes a character off; Esc clears it."
                )
            } else {
                list
            }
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
                    ForEach(model.visible) { entry in
                        ClipboardRow(
                            entry: entry,
                            row: model.details.row(for: entry),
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
                            // By the entry's kind: nothing the entry holds is read to draw
                            // a row. Text has its text and files have their paths.
                            if entry.kind != .image {
                                Button(model.canPaste ? "Paste as Plain Text" : "Copy as Plain Text") { model.pastePlain(entry) }
                            }
                            if model.canPaste {
                                Button("Copy") { model.copy(entry) }
                            }
                            Divider()
                            Button("Preview") { model.show(entry) }
                            Button(entry.isPinned ? "Unpin" : "Pin") { model.togglePin(entry) }
                            Button(entry.isHidden ? "Show Normally" : "Hide as Credential") { model.toggleHidden(entry) }
                            Divider()
                            Button("Remove") { model.remove(entry) }
                        }
                    }
                }
                .padding(.horizontal, Self.edge)
                .padding(.vertical, 8)
            }
            // The selected row is kept in view: when another is selected, and when it
            // moves, as a pinned entry does.
            .onChange(of: Place(id: model.selectedID, index: model.selectedIndex)) { place in
                if let selected = place.id {
                    proxy.scrollTo(selected)
                }
            }
        }
    }

    private struct Place: Equatable {
        var id: ClipboardEntry.ID?
        var index: Int?
    }

    /// What to do with the selected entry, as ordinary buttons with their keys beside
    /// the titles, and the way to empty the history.
    private var footer: some View {
        HStack(spacing: 8) {
            if model.canPaste {
                actionButton("Paste", keys: "↩", help: "Paste into the app you are in") { model.perform(.paste) }
            } else {
                // Pasting into another app takes Accessibility access.
                actionButton("Copy", keys: "↩", help: "Put it on the clipboard. Pasting for you takes Accessibility access.") { model.perform(.paste) }
            }
            actionButton("Plain", keys: "⇧↩", help: "The text alone, without its formatting. Copied files go as their paths. A picture has no text and goes as it is.") {
                model.perform(.pastePlain)
            }
            actionButton(model.selectedEntry?.isPinned == true ? "Unpin" : "Pin", keys: "⌘P", help: "Keep it at the top, also when the history is cleared") {
                model.perform(.togglePin)
            }
            actionButton("Remove", keys: model.isFiltering ? "⌘⌫" : "⌫", help: "Take it out of the history") { model.perform(.remove) }
            Spacer()
            if model.content == .list {
                Text(Self.countLabel(shown: model.visible.count, of: model.entries.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button {
                model.perform(.clear)
            } label: {
                HStack(spacing: 6) {
                    Text("Clear")
                    Text("⇧⌘⌫")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .focusable(false)
            .disabled(!model.entries.contains { !$0.isPinned })
            .help("Forget everything in the history that is not pinned")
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

    /// While a filter narrows the list: how many of how many.
    static func countLabel(shown: Int, of all: Int) -> String {
        shown == all ? countLabel(all) : "\(shown) of \(all)"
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
/// app's name and how long ago it was copied. At the end of the row, a pin if it is
/// pinned.
///
/// Everything it shows was worked out before: drawing a row reads nothing of its entry
/// but its date and whether it is pinned.
private struct ClipboardRow: View {
    let entry: ClipboardEntry
    let row: ClipboardRowDetails.Row
    let isSelected: Bool
    let thumbnails: ClipboardThumbnails
    let now: Date

    @State private var image: NSImage?
    @State private var isHovered = false

    var body: some View {
        let summary = row.summary
        let detail = [row.kind, row.app?.name, ClipboardRowDetails.age(of: entry.date, now: now)].compactMap { $0 }.joined(separator: " · ")
        let quiet = isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8) : Color.secondary
        return HStack(spacing: 12) {
            picture(for: summary.flavor)
                .frame(width: ClipboardHistoryView.pictureSize, height: ClipboardHistoryView.pictureSize)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = row.app?.icon {
                        // Which app it was copied in.
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 20, height: 20)
                            .offset(x: 7, y: 6)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body)
                    // An address is cut in the middle, so that both the site and the end
                    // of it stay; other text runs on to a second line.
                    .lineLimit(summary.flavor == .link ? 1 : 2)
                    .truncationMode(summary.flavor == .link ? .middle : .tail)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                Text(detail)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(quiet)
            }
            .padding(.leading, 4)
            Spacer(minLength: 0)
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(quiet)
                    .help("Pinned: stays at the top and is kept when the history is cleared")
            }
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
        // A hidden entry is read out as that, not as its dots.
        .accessibilityLabel("\(summary.flavor == .hidden ? "Hidden credential" : row.title), \(detail)\(entry.isPinned ? ", pinned" : "")")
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
            if let icon = row.fileIcon {
                Image(nsImage: icon)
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
        case .hidden:
            // A lock, whatever is behind it: no picture, no colour, no file's icon.
            tile("lock.fill", tint: .gray)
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
        // Of a hidden picture no small picture is made either.
        guard entry.kind == .image, !entry.isHidden, image == nil else {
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
