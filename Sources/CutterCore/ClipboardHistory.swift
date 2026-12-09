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
    /// Kept at the head of the history, and kept when the history is cleared.
    public var isPinned: Bool
    /// The kind of credential this was recognised as when it was taken in, if any.
    public var secret: ClipboardSecretKind?
    /// The user's own word on whether to show it: hidden although nothing was
    /// recognised, or shown although something was. Nil leaves it to what was recognised.
    public var isHiddenByUser: Bool?

    public init(
        id: UUID = UUID(), date: Date, kind: Kind, items: [[Representation]], source: String? = nil, isPinned: Bool = false,
        secret: ClipboardSecretKind? = nil, isHiddenByUser: Bool? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.items = items
        self.source = source
        self.isPinned = isPinned
        self.secret = secret
        self.isHiddenByUser = isHiddenByUser
    }

    /// Whether what the entry holds is kept off the screen: a recognised credential,
    /// unless the user said to show it, or anything the user said to hide. A hidden
    /// entry is pasted like any other; only showing it and searching it differ.
    public var isHidden: Bool {
        isHiddenByUser ?? (secret != nil)
    }

    /// What a hidden entry is called in place of what it holds.
    public var hiddenKind: ClipboardSecretKind? {
        isHidden ? (secret ?? .secret) : nil
    }

    /// An entry encoded without saying whether it is pinned reads as not pinned.
    /// Nothing writes entries anywhere today; this only keeps the encoded form open
    /// to entries that leave the field out.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        date = try values.decode(Date.self, forKey: .date)
        kind = try values.decode(Kind.self, forKey: .kind)
        items = try values.decode([[Representation]].self, forKey: .items)
        source = try values.decodeIfPresent(String.self, forKey: .source)
        isPinned = try values.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        secret = try values.decodeIfPresent(ClipboardSecretKind.self, forKey: .secret)
        isHiddenByUser = try values.decodeIfPresent(Bool.self, forKey: .isHiddenByUser)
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

    /// The entry as text and nothing else, for pasting without its formatting: the
    /// text of a text entry, and the paths of copied files, one to a line. A picture
    /// has none.
    public var plainText: String? {
        switch kind {
        case .text: return text
        case .files:
            let paths = fileURLs.map(\.path)
            return paths.isEmpty ? nil : paths.joined(separator: "\n")
        case .image: return nil
        }
    }

    /// The same entry holding only that text.
    public var asPlainText: ClipboardEntry? {
        guard let plainText, !plainText.isEmpty else {
            return nil
        }
        let item = [Representation(type: ClipboardRules.plainText, data: Data(plainText.utf8))]
        return ClipboardEntry(id: id, date: date, kind: .text, items: [item], source: source, isPinned: isPinned)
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

    /// The first of the entry's text, for showing a long text without reading all of
    /// it: up to `maxBytes` of it, and whether that is the whole.
    public func textPrefix(maxBytes: Int) -> (text: String, isWhole: Bool) {
        var bytes = Data()
        var isWhole = true
        for item in items {
            guard let data = item.first(where: { $0.type == ClipboardRules.plainText })?.data else {
                continue
            }
            if !bytes.isEmpty {
                bytes.append(0x0A)
            }
            let room = maxBytes - bytes.count
            if data.count > room {
                bytes.append(data.prefix(max(room, 0)))
                isWhole = false
                break
            }
            bytes.append(data)
        }
        var text = String(decoding: bytes, as: UTF8.self)
        // A character cut in two at the end reads as the replacement mark.
        if !isWhole, text.unicodeScalars.last == "\u{FFFD}" {
            text.unicodeScalars.removeLast()
        }
        return (text, isWhole)
    }

    /// The picture of an image entry, in the format it is kept in. A copied file can
    /// carry one too.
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

/// What was copied while Cutter ran: the pinned entries first, in the order they were
/// pinned, then the others, newest first.
///
/// A copy of something already in the history moves that entry to the top of the
/// others; a pinned entry stays where it is. The history has a limit on entries and one
/// on memory, and gives up its oldest entries that are not pinned to stay within them.
/// Pinned entries are never given up, and the newest copy is always kept.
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

    public enum PinResult: Equatable, Sendable {
        case pinned
        case unpinned
        /// The pinned entries would be past the history's limits.
        case tooMany
        case notFound
    }

    public private(set) var entries: [ClipboardEntry] = []
    public var limits: Limits

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    public var byteCount: Int {
        entries.reduce(0) { $0 + $1.byteCount }
    }

    /// How many entries are pinned. They are the first so many.
    public var pinnedCount: Int {
        entries.firstIndex { !$0.isPinned } ?? entries.count
    }

    @discardableResult
    public mutating func add(_ entry: ClipboardEntry) -> AddResult {
        guard entry.byteCount <= limits.bytesPerEntry else {
            return .tooLarge
        }
        if let index = entries.firstIndex(where: { $0.hasSameContent(as: entry) }) {
            // The same thing copied again: the entry it already has comes to the top.
            entries[index].source = entry.source ?? entries[index].source
            moveToTop(id: entries[index].id, date: entry.date)
            return .movedToTop
        }
        var entry = entry
        entry.isPinned = false
        entries.insert(entry, at: pinnedCount)
        // The oldest that are not pinned go first. The one just added stays.
        while entries.count - pinnedCount > 1, entries.count > limits.entries || byteCount > limits.bytesInAll {
            entries.removeLast()
        }
        return .added
    }

    /// An entry was used again, pasted from the history for one. Among the entries that
    /// are not pinned it comes to the top; a pinned entry keeps its place.
    public mutating func moveToTop(id: ClipboardEntry.ID, date: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return
        }
        entries[index].date = date
        guard !entries[index].isPinned else {
            return
        }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: pinnedCount)
    }

    /// Pins an entry, or lets go of a pinned one. A newly pinned entry goes below the
    /// entries already pinned, so that their places do not change. One that is let go
    /// goes back among the others where its date puts it.
    @discardableResult
    public mutating func togglePin(id: ClipboardEntry.ID) -> PinResult {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return .notFound
        }
        var entry = entries[index]
        if entry.isPinned {
            entries.remove(at: index)
            entry.isPinned = false
            let place = entries[pinnedCount...].firstIndex { $0.date <= entry.date } ?? entries.count
            entries.insert(entry, at: place)
            return .unpinned
        }
        let pinned = entries[..<pinnedCount]
        let bytes = pinned.reduce(0) { $0 + $1.byteCount } + entry.byteCount
        guard pinned.count + 1 <= limits.entries, bytes <= limits.bytesInAll else {
            return .tooMany
        }
        entries.remove(at: index)
        entry.isPinned = true
        entries.insert(entry, at: pinnedCount)
        return .pinned
    }

    public mutating func remove(id: ClipboardEntry.ID) {
        entries.removeAll { $0.id == id }
    }

    /// The user's word on whether an entry is shown. Returns whether there is such an
    /// entry.
    @discardableResult
    public mutating func setHidden(_ hidden: Bool, id: ClipboardEntry.ID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return false
        }
        entries[index].isHiddenByUser = hidden
        return true
    }

    /// Forgets everything that is not pinned.
    public mutating func clear() {
        entries.removeAll { !$0.isPinned }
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

    /// Text that says nothing: empty, or only spaces, line breaks and the mark that
    /// stands in for a picture inside text (U+FFFC).
    public static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { blankMarks.contains($0) || $0.properties.isWhitespace }
    }

    /// The stand-in for a picture inside text, and the two characters that have no
    /// width at all.
    private static let blankMarks: Set<Unicode.Scalar> = ["\u{FFFC}", "\u{200B}", "\u{FEFF}"]

    /// What to keep of a copy whose items offer these formats: the kind of entry it
    /// makes and, for each item in the same order, the formats to read of it (none for
    /// an item that is left out). Nil when there is nothing in it that Cutter keeps.
    ///
    /// Files come before text and text before pictures: a copied file also offers its
    /// name as text, and copied text sometimes a picture of itself.
    ///
    /// - A single copied file that comes with a picture may keep the picture beside the
    ///   reference to the file. That is how a picture file is put on the clipboard to
    ///   paste as a picture where pictures go and as a file in Finder, and the entry
    ///   put back then pastes the same two ways. Whoever reads the copy keeps the
    ///   picture only when the file is a picture file.
    /// - `textIsBlank` says that the text offered says nothing. A picture offered
    ///   with such text is kept as the picture it is.
    ///
    /// Only the formats named here are ever read. Formats private to one app are left
    /// where they are: reading them makes the app they came from produce each one.
    public static func plan(for items: [[String]], textIsBlank: Bool = false) -> (kind: ClipboardEntry.Kind, types: [[String]])? {
        let files = items.filter { $0.contains(fileURL) }
        if !files.isEmpty {
            return (.files, items.map { offered in
                guard offered.contains(fileURL) else {
                    return []
                }
                let picture = files.count == 1 ? imageTypes.first(where: offered.contains) : nil
                return [fileURL] + (picture.map { [$0] } ?? [])
            })
        }
        let hasPicture = items.contains { offered in imageTypes.contains(where: offered.contains) }
        if items.contains(where: { $0.contains(plainText) }), !(textIsBlank && hasPicture) {
            return (.text, items.map { offered in
                offered.contains(plainText) ? [plainText] + richTextTypes.filter(offered.contains) : []
            })
        }
        if hasPicture {
            return (.image, items.map { offered in imageTypes.first(where: offered.contains).map { [$0] } ?? [] })
        }
        return nil
    }

    /// Whether a copy offers both text and a picture and no file, which is when the
    /// text has to be looked at before it is known what to keep.
    public static func offersTextAndPicture(_ items: [[String]]) -> Bool {
        !items.contains { $0.contains(fileURL) }
            && items.contains { $0.contains(plainText) }
            && items.contains { offered in imageTypes.contains(where: offered.contains) }
    }
}
