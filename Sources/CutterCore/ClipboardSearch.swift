import Foundation

/// Finding entries by what was typed.
///
/// What is typed is taken as words. An entry matches when each word is somewhere in
/// what can be searched of it, in any order, whatever the case and whatever accents
/// the letters carry. Nothing typed matches everything.
public enum ClipboardSearch {
    /// Text as it is compared: without case and without accents.
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The words of what was typed, folded.
    public static func words(of query: String) -> [String] {
        fold(query).split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
    }

    /// `text` is folded already.
    public static func matches(_ text: String, words: [String]) -> Bool {
        words.allSatisfy { text.contains($0) }
    }

    /// What can be searched of an entry, folded: the whole text of a text entry, the
    /// address and the name of a link, and the names of copied files. The formatting
    /// kept with text is not searched, and a picture has nothing to search.
    ///
    /// Of a hidden entry nothing it holds is searched. It is found by what it is: the
    /// words "credential", "secret" and "hidden", and its kind.
    public static func text(of entry: ClipboardEntry) -> String {
        if let kind = entry.hiddenKind {
            return fold("credential secret hidden \(kind.label)")
        }
        var parts: [String] = []
        switch entry.kind {
        case .text:
            if let text = entry.text {
                parts.append(text)
            }
            for type in [ClipboardRules.url, ClipboardRules.urlName] {
                if let more = entry.string(of: type), !parts.contains(more) {
                    parts.append(more)
                }
            }
        case .files:
            parts = entry.fileURLs.map(\.lastPathComponent)
        case .image:
            break
        }
        return fold(parts.joined(separator: "\n"))
    }
}

/// What is worked out of an entry once, when it is taken into the history, so that
/// showing it and searching it later read nothing of the entry again.
public struct ClipboardDigest: Equatable, Sendable {
    /// The ways to describe the entry in a row; see `ClipboardSummary.readings`.
    public var readings: [ClipboardSummary]
    /// What is searched; see `ClipboardSearch.text(of:)`.
    public var searchText: String

    public init(readings: [ClipboardSummary], searchText: String) {
        self.readings = readings
        self.searchText = searchText
    }

    /// `home` is the user's home folder, shown as `~` in the folder of a copied file.
    public init(_ entry: ClipboardEntry, home: String? = nil) {
        self.init(readings: ClipboardSummary.readings(of: entry, home: home), searchText: ClipboardSearch.text(of: entry))
    }
}

/// Whether text reads as code, which is shown in a typeface where every character is
/// as wide as the next. A guess from how the lines begin and end: a third of the
/// lines, among the first two hundred that are not empty, are indented or carry the
/// marks code is made of.
public enum ClipboardCode {
    public static func looksLikeCode(_ text: String) -> Bool {
        var lines = 0
        var signs = 0
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline).prefix(400) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                continue
            }
            lines += 1
            if line.hasPrefix("\t") || line.hasPrefix("  ") || isCode(trimmed) {
                signs += 1
            }
            if lines == 200 {
                break
            }
        }
        // A single indented line of prose is not code.
        if lines == 1 {
            return text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline).first
                .map { isCode($0.trimmingCharacters(in: .whitespaces)) } ?? false
        }
        return lines > 0 && signs * 3 >= lines
    }

    private static let endings = ["{", "}", ";", "(", "[", "]", "},", "],", ");", "*/", "\\"]
    private static let beginnings = ["//", "#!", "$ ", "</", "/*", "#include", "@import", "import ", "func ", "def ", "const ", "let ", "var ", "return ", "<?", "<!"]
    private static let marks = ["=>", "->", "==", "!=", "&&", "||", ":=", "();", "</", "/>", " = ", "::"]

    private static func isCode(_ line: String) -> Bool {
        endings.contains(where: line.hasSuffix) || beginnings.contains(where: line.hasPrefix) || marks.contains(where: line.contains)
    }
}
