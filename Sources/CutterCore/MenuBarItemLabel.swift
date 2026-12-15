import Foundation

/// What a row in the list of hidden menu bar icons says about one item: worked out
/// from what the item says of itself and the name of its app.
///
/// An item in the menu bar may have a title, a description, both or neither. Most that
/// have one say what they are. Some say only how many of something there are, " 3"
/// with a space before it, or show a lone dot: that is a badge, not a name. Such an
/// item is called by its app's name, and the count goes to the end of the row.
public struct MenuBarItemLabel: Equatable, Sendable {
    /// What the row is called.
    public var title: String
    /// The app's name, where the row is called something else.
    public var detail: String?
    /// A count or a lone dot the item shows in the menu bar; drawn at the end of the row.
    public var badge: String?

    public init(title: String, detail: String? = nil, badge: String? = nil) {
        self.title = title
        self.detail = detail
        self.badge = badge
    }

    /// What the row is called when neither the item nor its app says anything.
    public static let fallbackTitle = "Menu bar item"

    /// The label for an item with this title and description, of an app with this name.
    ///
    /// Each is tidied first, and one that is empty then counts as missing. Of title
    /// and description, the first that is a badge is the badge, and the first that is
    /// not is what the item calls itself. The row is called that, with the app's name
    /// under it; an item that calls itself nothing, or only what its app is called,
    /// is called by the app's name alone.
    public init(title: String?, description: String?, appName: String) {
        let app = Self.tidied(appName)
        let own = [title, description].compactMap { Self.tidied($0 ?? "").nonEmpty }
        let name = own.first { !Self.isBadge($0) }

        self.badge = own.first(where: Self.isBadge)
        if let name, name.caseInsensitiveCompare(app) != .orderedSame {
            self.title = name
            self.detail = app.nonEmpty
        } else {
            self.title = app.nonEmpty ?? Self.fallbackTitle
            self.detail = nil
        }
    }

    /// A text without anything before or after it that does not show, and with one
    /// space wherever it had several, a tab or a line end inside. A text of nothing
    /// that shows comes out empty.
    public static func tidied(_ text: String) -> String {
        text.trimmingCharacters(in: unseen)
            .unicodeScalars
            .split(whereSeparator: { CharacterSet.whitespacesAndNewlines.contains($0) })
            .map { String(String.UnicodeScalarView($0)) }
            .joined(separator: " ")
    }

    /// What does not show at the ends of a text: spaces of every kind, line ends,
    /// control characters, and the marks without width. Inside a text the marks
    /// without width are left alone: they hold some characters together.
    private static let unseen = CharacterSet.whitespacesAndNewlines
        .union(.controlCharacters)
        .union(CharacterSet(charactersIn: "\u{200B}\u{2060}\u{FEFF}"))

    /// The dots an item may show to say that there is something new.
    private static let dots: Set<Character> = ["•", "●", "∙", "·", "⬤", "◉"]

    /// Whether a tidied text is a badge and not a name: a bare count, one to four
    /// digits with or without a plus after them, or a lone dot. Anything more is a
    /// text of its own: a percentage, a temperature, a time, initials, a word.
    public static func isBadge(_ text: String) -> Bool {
        isCount(text) || isDot(text)
    }

    /// One to four digits, with or without a plus after them: "1", "42", "99+".
    public static func isCount(_ text: String) -> Bool {
        let digits = text.hasSuffix("+") ? text.dropLast() : Substring(text)
        return (1...4).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// A lone dot.
    public static func isDot(_ text: String) -> Bool {
        text.count == 1 && dots.contains(text.first!)
    }

    /// The row read out: what it is called, whose it is, and its count. A dot says
    /// nothing that can be read out.
    public var spoken: String {
        var parts = [title]
        if let detail {
            parts.append(detail)
        }
        if let badge, Self.isCount(badge) {
            parts.append(badge)
        }
        return parts.joined(separator: ", ")
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
