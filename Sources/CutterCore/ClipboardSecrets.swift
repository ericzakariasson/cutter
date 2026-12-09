import Foundation

/// What kind of credential a copy is, for the few words that stand in for it where it
/// is not shown.
public enum ClipboardSecretKind: String, Codable, Sendable, CaseIterable {
    case privateKey
    case apiKey
    case accessToken
    case jwt
    case authHeader
    case credentialsURL
    case password
    case secret

    public var label: String {
        switch self {
        case .privateKey: return "Private key"
        case .apiKey: return "API key"
        case .accessToken: return "Access token"
        case .jwt: return "JWT"
        case .authHeader: return "Auth header"
        case .credentialsURL: return "Credentials URL"
        case .password: return "Password"
        case .secret: return "Secret"
        }
    }
}

/// Recognises copied credentials by their shape: private keys, the keys and tokens of
/// well-known services, JWTs, authorization headers, addresses with a password in
/// them, and assignments whose name says that the value is a secret.
///
/// It looks at text and nothing else, decides from the text alone, and keeps nothing.
/// Whoever calls it does so off the main thread: a long text takes a moment. What it
/// finds is a kind, never the place or the text that matched.
///
/// It errs on both sides. A password that looks like a word is not recognised unless
/// its line names it; an example in documentation with a made-up but well-formed
/// token is taken for a credential.
public enum ClipboardSecrets {
    /// How much of a text is looked at: its first megabyte.
    public static let inspectedBytes = 1_000_000

    /// The kind of credential in an entry, if it holds one: in its text, in the
    /// address of a copied link, or, for text copied in a password manager, by where
    /// it came from.
    public static func kind(of entry: ClipboardEntry) -> ClipboardSecretKind? {
        guard entry.kind == .text else {
            return nil
        }
        if let kind = kind(ofText: entry.textPrefix(maxBytes: inspectedBytes).text) {
            return kind
        }
        if let address = entry.string(of: ClipboardRules.url), let kind = kind(ofText: String(address.prefix(8_192))) {
            return kind
        }
        // A password manager marks what it copies, and such a copy is never kept at
        // all. Should one arrive without the mark, it is at least not shown.
        if let source = entry.source, isPasswordManager(source) {
            return .password
        }
        return nil
    }

    /// The kind of credential in a text, if there is one anywhere in it.
    public static func kind(ofText text: String) -> ClipboardSecretKind? {
        guard !text.isEmpty else {
            return nil
        }
        let all = NSRange(text.startIndex..., in: text)
        for rule in rules {
            var found = false
            rule.regex.enumerateMatches(in: text, range: all) { match, _, stop in
                guard let match else {
                    return
                }
                if let check = rule.check {
                    let group = match.numberOfRanges > 1 ? match.range(at: match.numberOfRanges - 1) : match.range
                    guard let range = Range(group, in: text), check(String(text[range])) else {
                        return
                    }
                }
                found = true
                stop.pointee = true
            }
            if found {
                return rule.kind
            }
        }
        return assignmentKind(in: text)
    }

    // MARK: - Password managers

    /// Bundle identifiers of password managers, by how they begin: each has helpers and
    /// versions under the same beginning.
    public static let passwordManagerPrefixes = [
        "com.agilebits.onepassword",
        "com.1password.",
        "com.bitwarden.",
        "org.keepassxc.",
        "com.dashlane.",
        "com.lastpass.",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "in.sinew.Enpass",
        "com.markmcguill.strongbox",
        "me.proton.pass",
    ]

    public static func isPasswordManager(_ bundleIdentifier: String) -> Bool {
        let identifier = bundleIdentifier.lowercased()
        return passwordManagerPrefixes.contains { identifier.hasPrefix($0.lowercased()) }
    }

    // MARK: - Shapes

    private struct Rule {
        let regex: NSRegularExpression
        let kind: ClipboardSecretKind
        /// Looks at the last group of a match, or at all of it, and can turn it down.
        var check: ((String) -> Bool)?
    }

    /// Not in the middle of a word or of a longer run of the same characters.
    private static let before = "(?<![A-Za-z0-9])"
    private static let after = "(?![A-Za-z0-9])"

    private static func rule(_ pattern: String, _ kind: ClipboardSecretKind, check: ((String) -> Bool)? = nil) -> Rule {
        // The patterns are constants; one that does not compile is a mistake in this file.
        Rule(regex: try! NSRegularExpression(pattern: pattern), kind: kind, check: check)
    }

    /// A token of a service: its beginning, then so many characters of its alphabet.
    private static func token(_ beginning: String, _ body: String, _ kind: ClipboardSecretKind, check: ((String) -> Bool)? = nil) -> Rule {
        rule(before + beginning + "(" + body + ")" + after, kind, check: check)
    }

    private static let word = "[A-Za-z0-9]"
    private static let wordDashes = "[A-Za-z0-9_-]"

    /// In the order they are tried: what says most about the copy comes first.
    private static let rules: [Rule] = [
        // A private key in its armour, of any algorithm, encrypted or not, also PGP's.
        rule("-----BEGIN" + " [A-Z0-9 ]{0,40}PRIVATE" + " KEY(?: BLOCK)?-----", .privateKey),

        // An authorization header with its value, and a bearer token on its own.
        rule("(?i)\\bauthorization[\"']?\\s*[:=]\\s*[\"']?(?:bearer|basic|token|digest)\\s+([A-Za-z0-9._~+/=-]{8,})", .authHeader) {
            !isPlaceholder($0)
        },
        rule(before + "[Bb]earer\\s+([A-Za-z0-9._~+/=-]{16,})", .authHeader) {
            !isPlaceholder($0) && hasLetterAndDigit($0)
        },

        // An address with a name and a password before the host. The name can be empty.
        rule("(?<![A-Za-z0-9+.-])[A-Za-z][A-Za-z0-9+.-]{1,30}://[^\\s/@:]*:([^\\s/@]+)@[^\\s/@:]", .credentialsURL) {
            !isPlaceholder($0.removingPercentEncoding ?? $0)
        },

        // Keys and tokens of services, by how they begin and what follows.
        token("sk-", "(?:ant-|proj-|svcacct-|admin-)?" + wordDashes + "{20,}", .apiKey, check: hasLetterAndDigit),
        token("[sr]k_(?:live|test)_", word + "{16,}", .apiKey),
        token("whsec_", "[A-Za-z0-9+/=]{24,}", .secret),
        token("xai-", word + "{40,}", .apiKey),
        token("gh[pousr]_", word + "{36,}", .accessToken),
        token("github_pat_", "[A-Za-z0-9_]{40,}", .accessToken),
        token("glpat-", wordDashes + "{20,}", .accessToken),
        token("(?:AKIA|ASIA|AIDA)", "[A-Z0-9]{16}", .apiKey),
        token("xox[bpars]-", "[A-Za-z0-9-]{10,}", .accessToken, check: hasLetterAndDigit),
        token("xapp-", "[A-Za-z0-9-]{10,}", .accessToken, check: hasLetterAndDigit),
        token("AIza", wordDashes + "{35}", .apiKey),
        token("ya29\\.", wordDashes + "{20,}", .accessToken),
        token("npm_", word + "{36}", .accessToken),
        token("pypi-", wordDashes + "{40,}", .accessToken),
        token("hf_", word + "{30,}", .accessToken),
        token("lin_api_", word + "{30,}", .apiKey),
        token("SG\\.", wordDashes + "{16,}\\." + wordDashes + "{16,}", .apiKey),
        token("dop_v1_", "[a-f0-9]{64}", .accessToken),
        token("shp(?:at|ca|pa|ss)_", "[A-Fa-f0-9]{32}", .accessToken),

        // A JWT: three runs of base64url with dots between, the first a JSON object.
        rule("(?<![A-Za-z0-9_-])eyJ" + wordDashes + "{8,}\\." + wordDashes + "{8,}\\." + wordDashes + "{8,}(?![A-Za-z0-9_-])", .jwt),
    ]

    static func hasLetterAndDigit(_ text: String) -> Bool {
        text.contains(where: \.isNumber) && text.contains(where: \.isLetter)
    }

    // MARK: - Assignments

    /// A line that gives a value to a name: `NAME=value`, `export NAME="value"`,
    /// `"name": "value"`, `name: value`, `let name = "value"`.
    private static let assignment: NSRegularExpression = {
        let declaration = "(?:(?:export|set|setx|let|var|const|val|local|readonly|declare(?:\\s+-[A-Za-z]+)?)\\s+)?"
        return try! NSRegularExpression(pattern: "^\\s*" + declaration + "[\"']?([A-Za-z_][A-Za-z0-9_.-]{1,80})[\"']?(\\s*)([=:])(\\s*)(\\S.*?)\\s*$")
    }()

    /// The kind of secret a text assigns somewhere, if a line of it gives a value that
    /// is not a stand-in to a name that says the value is a secret.
    static func assignmentKind(in text: String) -> ClipboardSecretKind? {
        var lines = 0
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            lines += 1
            // A text of this many lines is not a file of settings.
            if lines > 20_000 {
                break
            }
            // An assignment needs a separator, and one of this length is something else.
            guard line.utf8.count <= 4_096, line.contains(where: { $0 == "=" || $0 == ":" }) else {
                continue
            }
            let line = String(line)
            guard let match = assignment.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let name = Range(match.range(at: 1), in: line), let separator = Range(match.range(at: 3), in: line),
                  let value = Range(match.range(at: 5), in: line)
            else {
                continue
            }
            guard let kind = secretKind(ofName: String(line[name])) else {
                continue
            }
            let isTight = match.range(at: 2).length == 0 && match.range(at: 4).length == 0 && line[separator] == "="
            if isSecretValue(String(line[value]), name: String(line[name]), isTight: isTight) {
                return kind
            }
        }
        return nil
    }

    /// The words of a name: `DB_PASSWORD`, `apiKey` and `client.secret` are two each.
    static func words(ofName name: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        let characters = Array(name)
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty {
                    words.append(current)
                    current = ""
                }
                previous = nil
                continue
            }
            if let previous, character.isUppercase {
                let next = characters.indices.contains(index + 1) ? characters[index + 1] : nil
                // "apiKey" breaks before K; "APIKey" before K too, where an acronym ends.
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && next?.isLowercase == true) {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
            previous = character
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words.map { $0.lowercased() }
    }

    /// What a name says its value is, going by its last word or two: `DB_PASSWORD` is
    /// a password and `max_tokens` is nothing.
    static func secretKind(ofName name: String) -> ClipboardSecretKind? {
        let words = words(ofName: name)
        guard let last = words.last else {
            return nil
        }
        let before = words.dropLast().last
        switch last {
        case "password", "passwd", "passphrase", "pwd":
            return .password
        case "pass":
            // Short for password in settings: DB_PASS. In code it is a word of its own.
            return isUpperCaseName(name) ? .password : nil
        case "token":
            return .accessToken
        case "secret":
            return .secret
        case "apikey":
            return .apiKey
        case "key":
            switch before {
            case "api", "access": return .apiKey
            case "private": return .privateKey
            case "secret", "auth", "signing", "encryption", "master": return .secret
            default: return nil
            }
        default:
            return nil
        }
    }

    /// A name written as settings write them: capitals, digits and underscores.
    static func isUpperCaseName(_ name: String) -> Bool {
        name.contains(where: \.isLetter) && name.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "_" }
    }

    /// Whether what stands after the separator is a secret written out: a literal, not
    /// a stand-in and not a piece of code that fetches the value from elsewhere.
    static func isSecretValue(_ raw: String, name: String, isTight: Bool) -> Bool {
        var value = Substring(raw)
        // `==`, `=>` and `:=` are comparisons and arrows, not assignments.
        if let first = value.first, first == "=" || first == ">" {
            return false
        }
        var isQuoted = false
        if let quote = value.first, quote == "\"" || quote == "'" || quote == "`" {
            value.removeFirst()
            guard let end = value.firstIndex(of: quote) else {
                return false
            }
            value = value[..<end]
            isQuoted = true
        } else {
            // Up to a comment, and without what ends a line of code or of JSON.
            if let comment = value.range(of: " #") ?? value.range(of: " //") {
                value = value[..<comment.lowerBound]
            }
            while let last = value.last, last == "," || last == ";" || last == " " {
                value.removeLast()
            }
        }
        let literal = String(value)
        guard literal.count >= 4, !literal.contains(where: \.isWhitespace), !isPlaceholder(literal) else {
            return false
        }
        if isQuoted {
            return true
        }
        // Not quoted: code that computes or looks up the value is not the value.
        guard !literal.contains(where: { "()[]{}<>$&*|\\".contains($0) }) else {
            return false
        }
        if isTight, isUpperCaseName(name) {
            // NAME=value, as a file of settings or a shell has it.
            return true
        }
        // Elsewhere a bare word is a variable or a type. Letters and digits together,
        // without the dot of a lookup, is a value written out.
        return literal.count >= 6 && hasLetterAndDigit(literal) && !literal.contains(".")
    }

    // MARK: - Stand-ins

    private static let placeholderWords: Set<String> = [
        "true", "false", "yes", "no", "on", "off", "null", "nil", "none", "undefined", "nan",
        "password", "passwd", "pass", "secret", "token", "key", "apikey", "api_key", "api-key",
        "string", "str", "text", "value", "env", "test", "demo", "default",
    ]

    private static let placeholderParts = [
        "your", "example", "placeholder", "changeme", "change_me", "change-me", "replace", "redacted",
        "dummy", "sample", "xxxx", "todo", "fixme", "insert", "...", "…",
    ]

    /// Whether a value is what documentation and templates put where a secret goes:
    /// nothing, a word such as "changeme" or "your-api-key", a variable, a run of x.
    public static func isPlaceholder(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        if value.isEmpty || placeholderWords.contains(lower) {
            return true
        }
        // xxx, ***, ---, and the like.
        if lower.allSatisfy({ "x*.-_•#?0".contains($0) }) {
            return true
        }
        if value.contains("<") && value.contains(">") {
            return true
        }
        if value.hasPrefix("$") || value.contains("${") || value.contains("$(") || value.contains("{{") {
            return true
        }
        if value.hasPrefix("%"), value.hasSuffix("%") {
            return true
        }
        return placeholderParts.contains { lower.contains($0) }
    }
}
