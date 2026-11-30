import Foundation

/// One thing that was copied: what Cutter keeps of it, and when.
///
/// The clipboard holds a copy as one or more items, each in several formats at once
/// (plain text and rich text, say). An entry keeps the formats Cutter has chosen, as the
/// bytes they came in, so that putting the entry back gives the app pasted into the same
/// choice it had the first time.
///
/// Entries are plain values and can be encoded. Cutter keeps them in memory only; that
/// they could be stored is deliberate, should a history that outlasts a restart be
/// wanted later.
public struct ClipboardEntry: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text
        case image
        case files
    }

    /// One format of one item: the system's name for it and the bytes.
    public struct Representation: Equatable, Codable, Sendable {
        public var type: String
        public var data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    public var id: UUID
    public var date: Date
    public var kind: Kind
    /// The formats kept of each item, in the items' order.
    public var items: [[Representation]]
    /// The bundle identifier of the app the copy came from, as far as that can be told:
    /// the app that said so itself, or the app in front when the copy was seen. It is
    /// for showing where an entry came from, and is no part of what the entry holds.
    public var source: String?

    public init(id: UUID = UUID(), date: Date, kind: Kind, items: [[Representation]], source: String? = nil) {
        self.id = id
        self.date = date
        self.kind = kind
        self.items = items
        self.source = source
    }

    public var byteCount: Int {
        items.reduce(0) { $0 + $1.reduce(0) { $0 + $1.data.count } }
    }

    /// Whether this is a copy of the same thing, whenever it was made.
    public func hasSameContent(as other: ClipboardEntry) -> Bool {
        kind == other.kind && items == other.items
    }

    /// The plain text of a text entry: every item's text, one per line.
    public var text: String? {
        let texts = items.compactMap { item in
            item.first { $0.type == ClipboardRules.plainText }.flatMap { String(data: $0.data, encoding: .utf8) }
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    /// The files of a files entry.
    public var fileURLs: [URL] {
        items.compactMap { item in
            guard let data = item.first(where: { $0.type == ClipboardRules.fileURL })?.data,
                  let url = URL(dataRepresentation: data, relativeTo: nil)
            else {
                return nil
            }
            // Finder hands out references to files; the path is what can be shown.
            return (url as NSURL).filePathURL ?? url
        }
    }

    /// The picture of an image entry, in the format it is kept in.
    public var image: Representation? {
        items.lazy.compactMap { item in item.first { ClipboardRules.imageTypes.contains($0.type) } }.first
    }

    /// The text on one line and no longer than `limit` characters, for a list.
    public func textPreview(limit: Int = 240) -> String {
        guard let text else {
            return ""
        }
        var preview = ""
        var lastWasSpace = true
        for character in text {
            if character.isWhitespace || character.isNewline {
                if !lastWasSpace {
                    preview.append(" ")
                }
                lastWasSpace = true
            } else {
                preview.append(character)
                lastWasSpace = false
            }
            if preview.count >= limit {
                return preview.trimmingCharacters(in: .whitespaces) + "…"
            }
        }
        return preview.trimmingCharacters(in: .whitespaces)
    }
}

/// What was copied while Cutter ran, newest first.
///
/// A copy of something already in the history moves that entry to the top. The history
/// has a limit on entries and one on memory, and gives up its oldest entries to stay
/// within them.
public struct ClipboardHistory: Equatable, Codable, Sendable {
    public struct Limits: Equatable, Codable, Sendable {
        public var entries: Int
        /// A single copy larger than this is not kept at all.
        public var bytesPerEntry: Int
        public var bytesInAll: Int

        public init(entries: Int = 100, bytesPerEntry: Int = 24 * 1024 * 1024, bytesInAll: Int = 128 * 1024 * 1024) {
            self.entries = entries
            self.bytesPerEntry = bytesPerEntry
            self.bytesInAll = bytesInAll
        }
    }

    public enum AddResult: Equatable, Sendable {
        case added
        case movedToTop
        case tooLarge
    }

    public private(set) var entries: [ClipboardEntry] = []
    public var limits: Limits

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    public var byteCount: Int {
        entries.reduce(0) { $0 + $1.byteCount }
    }

    @discardableResult
    public mutating func add(_ entry: ClipboardEntry) -> AddResult {
        guard entry.byteCount <= limits.bytesPerEntry else {
            return .tooLarge
        }
        if let index = entries.firstIndex(where: { $0.hasSameContent(as: entry) }) {
            // The same thing copied again: the entry it already has comes to the top.
            var known = entries.remove(at: index)
            known.date = entry.date
            known.source = entry.source ?? known.source
            entries.insert(known, at: 0)
            return .movedToTop
        }
        entries.insert(entry, at: 0)
        while entries.count > 1, entries.count > limits.entries || byteCount > limits.bytesInAll {
            entries.removeLast()
        }
        return .added
    }

    /// An entry was used again, pasted from the history for one.
    public mutating func moveToTop(id: ClipboardEntry.ID, date: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return
        }
        var entry = entries.remove(at: index)
        entry.date = date
        entries.insert(entry, at: 0)
    }

    public mutating func remove(id: ClipboardEntry.ID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }
}

/// Which copies Cutter keeps, and what of them.
public enum ClipboardRules {
    public static let plainText = "public.utf8-plain-text"
    public static let fileURL = "public.file-url"
    /// Kept with the plain text when offered, so that formatting and links survive. A
    /// copied link can carry its own name, the words that were linked.
    public static let richTextTypes = ["public.rtf", "public.html", "public.url", "public.url-name"]
    public static let url = "public.url"
    public static let urlName = "public.url-name"
    /// Where an app says which app a copy comes from (see nspasteboard.org).
    public static let sourceMark = "org.nspasteboard.source"
    /// In order of preference: of the formats a picture is offered in, the first is kept.
    public static let imageTypes = ["public.png", "public.jpeg", "public.heic", "com.compuserve.gif", "public.tiff"]

    /// Why a copy is left out. Password managers and the like mark what they put on the
    /// clipboard with these (see nspasteboard.org); Cutter never keeps such a copy.
    public enum Mark: String, Equatable, Sendable {
        /// A secret, such as a password.
        case concealed
        /// Meant to be on the clipboard for a moment only.
        case transient
        /// Put there by a program, not copied by the user.
        case autoGenerated = "auto-generated"
    }

    public static let marks: [String: Mark] = [
        "org.nspasteboard.ConcealedType": .concealed,
        "org.nspasteboard.TransientType": .transient,
        "org.nspasteboard.AutoGeneratedType": .autoGenerated,
        // Older marks, from before the three above were agreed on.
        "com.agilebits.onepassword": .concealed,
        "de.petermaurer.TransientPasteboardType": .transient,
        "com.typeit4me.clipping": .autoGenerated,
        "Pasteboard generator type": .autoGenerated,
    ]

    /// What macOS puts on a copy made on another of the user's devices (Universal
    /// Clipboard). Such a copy is not on this Mac yet: reading it fetches it from the
    /// other device, which takes a moment and shows there. Cutter leaves it unread.
    public static let fromAnotherDevice = "com.apple.is-remote-clipboard"

    public static func isFromAnotherDevice(_ types: [String]) -> Bool {
        types.contains(fromAnotherDevice)
    }

    /// The mark on a copy offered in these formats, if it has one. Concealed counts
    /// before the others.
    public static func mark(in types: [String]) -> Mark? {
        let found = Set(types.compactMap { marks[$0] })
        return [Mark.concealed, .transient, .autoGenerated].first(where: found.contains)
    }

    /// What to keep of a copy whose items offer these formats: the kind of entry it
    /// makes and, for each item in the same order, the formats to read of it (none for
    /// an item that is left out). Nil when there is nothing in it that Cutter keeps.
    ///
    /// Files come before text and text before pictures: a copied file also offers its
    /// name as text, and copied text sometimes a picture of itself.
    ///
    /// Only the formats named here are ever read. Formats private to one app are left
    /// where they are: reading them makes the app they came from produce each one.
    public static func plan(for items: [[String]]) -> (kind: ClipboardEntry.Kind, types: [[String]])? {
        if items.contains(where: { $0.contains(fileURL) }) {
            return (.files, items.map { $0.contains(fileURL) ? [fileURL] : [] })
        }
        if items.contains(where: { $0.contains(plainText) }) {
            return (.text, items.map { offered in
                offered.contains(plainText) ? [plainText] + richTextTypes.filter(offered.contains) : []
            })
        }
        if items.contains(where: { offered in imageTypes.contains(where: offered.contains) }) {
            return (.image, items.map { offered in imageTypes.first(where: offered.contains).map { [$0] } ?? [] })
        }
        return nil
    }
}
