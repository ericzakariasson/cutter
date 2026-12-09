import Foundation

/// A colour written out as text: `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(r, g, b)` or
/// `rgba(r, g, b, a)`. Components are fractions of one.
public struct ClipboardColor: Hashable, Sendable {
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
    /// Everything that follows the site: the path, what is asked for and the place on
    /// the page. For telling apart two links that `rest` does not.
    public var whole: String
    /// The address as it was copied, for two links that even `whole` does not tell apart:
    /// `http` and `https`, say, or with and without "www.".
    public var address: String

    public init(site: String, rest: String, name: String? = nil, whole: String? = nil, address: String = "") {
        self.site = site
        self.rest = rest
        self.name = name
        self.whole = whole ?? rest
        self.address = address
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
        let path = parts.joined(separator: "/")
        let query = components.query.flatMap { $0.isEmpty ? nil : "?" + $0 } ?? ""
        let fragment = components.fragment.flatMap { $0.isEmpty ? nil : "#" + $0 } ?? ""
        // Behind a short path, what is asked for is shown from the start: there it is
        // usually what the link is. Behind a longer one it is left out until it is
        // needed to tell two links apart.
        var rest = parts.count <= 1 ? path + query : path
        if rest.isEmpty {
            rest = fragment
        }
        let name = name.map(ClipboardSummary.oneLine).flatMap { $0.isEmpty || $0 == address ? nil : $0 }
        self.init(site: site, rest: rest, name: name, whole: path + query + fragment, address: address)
    }

    /// The site first, then what tells this link from others there.
    public var title: String {
        rest.isEmpty ? site : "\(site) › \(rest)"
    }

    /// The site and everything that follows it.
    public var wholeTitle: String {
        whole.isEmpty ? site : "\(site) › \(whole)"
    }
}

/// What an entry is, in a person's terms, for a row in a list: a title that says what
/// it is and a few words on its kind.
///
/// It is made from the entry alone. Nothing is fetched: a link's title comes from its
/// address or from the name the copy carried, never from the page it leads to.
public struct ClipboardSummary: Hashable, Sendable {
    public enum Flavor: Hashable, Sendable {
        case link
        case color(ClipboardColor)
        case text
        case picture
        case files
        /// Kept off the screen: a credential, or something the user chose to hide.
        case hidden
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

    /// The entry on its own. In a list, two links can come out the same this way; see
    /// `tellingApart`.
    ///
    /// `home` is the user's home folder, shown as `~` in the folder of a copied file.
    public init(_ entry: ClipboardEntry, home: String? = nil) {
        self = Self.readings(of: entry, home: home)[0]
    }

    /// The ways to describe an entry, each saying more than the one before. There is
    /// always one. A link has up to three: with the part of its address that usually
    /// tells it apart, with all that follows the site, and with the address as copied.
    public static func readings(of entry: ClipboardEntry, home: String? = nil) -> [ClipboardSummary] {
        // A hidden entry has one description, and nothing it holds is in it.
        if let kind = entry.hiddenKind {
            return [hidden(entry, as: kind)]
        }
        switch entry.kind {
        case .image:
            return [ClipboardSummary(flavor: .picture, title: "Picture", kind: "Picture")]
        case .files:
            return [files(entry.fileURLs, home: home)]
        case .text:
            return text(entry)
        }
    }

    /// One description for each entry of a list, such that two links do not read the
    /// same where their addresses can tell them apart: links whose title and kind
    /// would be the same each say more, step by step, until they differ or have no
    /// more to say. Title and kind are all that is compared: not the app a copy came
    /// from and not its age, which a row shows beside them.
    public static func tellingApart(_ readings: [[ClipboardSummary]]) -> [ClipboardSummary] {
        var steps = [Int](repeating: 0, count: readings.count)
        while true {
            var rows: [ClipboardSummary: [Int]] = [:]
            for (index, step) in steps.enumerated() where !readings[index].isEmpty {
                rows[readings[index][step], default: []].append(index)
            }
            var saidMore = false
            for same in rows.values where same.count > 1 {
                for index in same where steps[index] + 1 < readings[index].count {
                    steps[index] += 1
                    saidMore = true
                }
            }
            if !saidMore {
                break
            }
        }
        return readings.indices.compactMap { readings[$0].isEmpty ? nil : readings[$0][steps[$0]] }
    }

    public static func tellingApart(_ entries: [ClipboardEntry], home: String? = nil) -> [ClipboardSummary] {
        tellingApart(entries.map { readings(of: $0, home: home) })
    }

    /// What stands where a hidden entry's title would be: the same for every one of
    /// them, so that it says nothing, not even how long the entry is.
    public static let hiddenTitle = "••••••••••••"

    /// A hidden entry: dots for a title, and for its kind what it was recognised as and
    /// how much there is of it. No character of it, and nothing made of its characters.
    private static func hidden(_ entry: ClipboardEntry, as kind: ClipboardSecretKind) -> ClipboardSummary {
        var amount: String?
        switch entry.kind {
        case .text:
            let count = entry.text?.count ?? 0
            amount = count == 1 ? "1 character" : "\(count) characters"
        case .files:
            let count = entry.fileURLs.count
            amount = count == 1 ? "1 file" : "\(count) files"
        case .image:
            amount = "a picture"
        }
        return ClipboardSummary(flavor: .hidden, title: hiddenTitle, kind: [kind.label, amount].compactMap { $0 }.joined(separator: ", "))
    }

    private static func text(_ entry: ClipboardEntry) -> [ClipboardSummary] {
        let text = entry.text ?? ""
        let name = entry.string(of: ClipboardRules.urlName)
        // The text is an address; or the text is the link's name and the address comes with it.
        let link = ClipboardLink(address: text, name: name)
            ?? entry.string(of: ClipboardRules.url).flatMap { ClipboardLink(address: $0, name: name ?? text) }
        if let link {
            // Each says more of the address than the one before; one that would add
            // nothing is left out.
            var addresses: [String] = []
            for address in [link.name == nil ? link.title : link.site, link.wholeTitle, link.address] where !address.isEmpty && !addresses.contains(address) {
                addresses.append(address)
            }
            if let name = link.name {
                // Below a name there is room for little: 40 characters from each end.
                // Two long addresses that differ only in between still read alike.
                return addresses.map { ClipboardSummary(flavor: .link, title: cut(name), kind: "Link · \(cutInTheMiddle($0, limit: 80))") }
            }
            return addresses.map { ClipboardSummary(flavor: .link, title: cutInTheMiddle($0), kind: "Link") }
        }
        if let color = ClipboardColor(text: text) {
            let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return [ClipboardSummary(flavor: .color(color), title: written.hasPrefix("#") ? written.uppercased() : written, kind: "Color")]
        }
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // The first line that says something: not a blank one, and not a lone bracket or rule.
        let meaningful = lines.lazy.map { oneLine(String($0)) }.first { $0.contains(where: { $0.isLetter || $0.isNumber }) }
        var title = meaningful ?? oneLine(text)
        if title.isEmpty {
            title = "Blank text"
        }
        return [ClipboardSummary(flavor: .text, title: cut(title), kind: lines.count > 1 ? "Text, \(lines.count) lines" : "Text")]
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

    /// An address keeps both its ends: the site, and the end that most often tells it
    /// from another. The limit is well past what a row has room for, so a row that cuts
    /// in the middle itself cuts this mark out with the rest.
    private static func cutInTheMiddle(_ text: String, limit: Int = 600) -> String {
        text.count > limit ? text.prefix(limit / 2) + "…" + text.suffix(limit / 2) : text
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
