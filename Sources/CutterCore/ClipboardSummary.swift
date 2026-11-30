import Foundation

/// A colour written out as text: `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(r, g, b)` or
/// `rgba(r, g, b, a)`. Components are fractions of one.
public struct ClipboardColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Nil unless the whole text is one colour.
    public init?(text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") {
            self.init(hex: String(text.dropFirst()))
        } else {
            self.init(function: text.lowercased())
        }
    }

    private init?(hex: String) {
        guard [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else {
            return nil
        }
        // The short forms give each digit twice.
        let digits = hex.count <= 4 ? hex.map { "\($0)\($0)" }.joined() : hex
        var values: [Double] = []
        var index = digits.startIndex
        while index < digits.endIndex {
            let next = digits.index(index, offsetBy: 2)
            guard let value = UInt8(digits[index..<next], radix: 16) else {
                return nil
            }
            values.append(Double(value) / 255)
            index = next
        }
        self.init(red: values[0], green: values[1], blue: values[2], alpha: values.count == 4 ? values[3] : 1)
    }

    private init?(function: String) {
        guard function.hasSuffix(")"), let open = function.firstIndex(of: "(") else {
            return nil
        }
        let name = function[..<open]
        guard name == "rgb" || name == "rgba" else {
            return nil
        }
        let parts = function[function.index(after: open)...].dropLast()
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
            .map { Double($0) }
        guard parts.count == (name == "rgb" ? 3 : 4), !parts.contains(nil) else {
            return nil
        }
        let values = parts.compactMap { $0 }
        guard values.prefix(3).allSatisfy({ (0...255).contains($0) }), values.count == 3 || (0...1).contains(values[3]) else {
            return nil
        }
        self.init(red: values[0] / 255, green: values[1] / 255, blue: values[2] / 255, alpha: values.count == 4 ? values[3] : 1)
    }
}

/// A copied web address, taken apart for showing: the site, and the part of the address
/// that tells it from other addresses on that site. Everything comes from the address
/// itself; nothing is looked up anywhere.
public struct ClipboardLink: Equatable, Sendable {
    /// The site without a leading "www.": `example.com`.
    public var site: String
    /// What follows the site, as far as it tells one link from another.
    public var rest: String
    /// The link's own name, when the copy carried one: the words that were linked.
    public var name: String?

    public init(site: String, rest: String, name: String? = nil) {
        self.site = site
        self.rest = rest
        self.name = name
    }

    /// Nil unless the whole text is one web address.
    public init?(address: String, name: String? = nil) {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, !address.contains(where: { $0.isWhitespace || $0.isNewline }),
              let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var site = components.host?.lowercased(), !site.isEmpty
        else {
            return nil
        }
        if site.hasPrefix("www."), site.count > 4 {
            site.removeFirst(4)
        }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: true)
        var rest = parts.joined(separator: "/")
        // With a short path it is what is asked for that tells the links apart.
        if parts.count <= 1, let query = components.query, !query.isEmpty {
            rest += "?" + query
        }
        if rest.isEmpty, let fragment = components.fragment, !fragment.isEmpty {
            rest = "#" + fragment
        }
        let name = name.map(ClipboardSummary.oneLine).flatMap { $0.isEmpty || $0 == address ? nil : $0 }
        self.init(site: site, rest: rest, name: name)
    }

    /// The site first, then what tells this link from others there.
    public var title: String {
        rest.isEmpty ? site : "\(site) › \(rest)"
    }
}

/// What an entry is, in a person's terms, for a row in a list: a title that says what
/// it is and a few words on its kind.
///
/// It is made from the entry alone. Nothing is fetched: a link's title comes from its
/// address or from the name the copy carried, never from the page it leads to.
public struct ClipboardSummary: Equatable, Sendable {
    public enum Flavor: Equatable, Sendable {
        case link
        case color(ClipboardColor)
        case text
        case picture
        case files
    }

    public var flavor: Flavor
    public var title: String
    /// The kind, with what there is to add to it: "Link", "Link · example.com",
    /// "Text, 12 lines", "Color", "File in ~/Desktop".
    public var kind: String

    public init(flavor: Flavor, title: String, kind: String) {
        self.flavor = flavor
        self.title = title
        self.kind = kind
    }

    /// `home` is the user's home folder, shown as `~` in the folder of a copied file.
    public init(_ entry: ClipboardEntry, home: String? = nil) {
        switch entry.kind {
        case .image:
            self.init(flavor: .picture, title: "Picture", kind: "Picture")
        case .files:
            self = Self.files(entry.fileURLs, home: home)
        case .text:
            self = Self.text(entry)
        }
    }

    private static func text(_ entry: ClipboardEntry) -> ClipboardSummary {
        let text = entry.text ?? ""
        let name = entry.string(of: ClipboardRules.urlName)
        // The text is an address; or the text is the link's name and the address comes with it.
        let link = ClipboardLink(address: text, name: name)
            ?? entry.string(of: ClipboardRules.url).flatMap { ClipboardLink(address: $0, name: name ?? text) }
        if let link {
            if let name = link.name {
                return ClipboardSummary(flavor: .link, title: cut(name), kind: "Link · \(link.site)")
            }
            return ClipboardSummary(flavor: .link, title: cut(link.title), kind: "Link")
        }
        if let color = ClipboardColor(text: text) {
            let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ClipboardSummary(flavor: .color(color), title: written.hasPrefix("#") ? written.uppercased() : written, kind: "Color")
        }
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // The first line that says something: not a blank one, and not a lone bracket or rule.
        let meaningful = lines.lazy.map { oneLine(String($0)) }.first { $0.contains(where: { $0.isLetter || $0.isNumber }) }
        var title = meaningful ?? oneLine(text)
        if title.isEmpty {
            title = "Blank text"
        }
        return ClipboardSummary(flavor: .text, title: cut(title), kind: lines.count > 1 ? "Text, \(lines.count) lines" : "Text")
    }

    private static func files(_ files: [URL], home: String?) -> ClipboardSummary {
        let folders = Set(files.map { $0.deletingLastPathComponent().path })
        let place = folders.count == 1 ? folders.first.map { " in \(abbreviate($0, home: home))" } ?? "" : ""
        switch files.count {
        case 0:
            return ClipboardSummary(flavor: .files, title: "File", kind: "File")
        case 1:
            return ClipboardSummary(flavor: .files, title: files[0].lastPathComponent, kind: "File\(place)")
        default:
            let names = files.map(\.lastPathComponent).joined(separator: ", ")
            return ClipboardSummary(flavor: .files, title: cut(names), kind: "\(files.count) files\(place)")
        }
    }

    static func abbreviate(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty, home != "/" else {
            return path
        }
        if path == home {
            return "~"
        }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// Runs of spaces, tabs and line breaks become one space each.
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    private static func cut(_ text: String, limit: Int = 200) -> String {
        text.count > limit ? text.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : text
    }
}

extension ClipboardEntry {
    /// The text kept in one format of the first item that has it.
    public func string(of type: String) -> String? {
        for item in items {
            if let data = item.first(where: { $0.type == type })?.data, let string = String(data: data, encoding: .utf8) {
                return string
            }
        }
        return nil
    }
}
