import Foundation
import Testing

@testable import CutterCore

// Every credential here is made up, and put together from pieces when a test runs: no
// line of this file holds anything shaped like a real key or token.

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// So many characters that look random, the same every time.
private func filler(_ count: Int, from alphabet: String = "aZ3kQ9mX7pL2vB8nR5tY1wC6dF4gH0jS") -> String {
    let characters = Array(alphabet)
    return String((0..<count).map { characters[($0 * 7 + 3) % characters.count] })
}

private func joined(_ pieces: String...) -> String {
    pieces.joined()
}

private func text(_ string: String, extra: [(String, String)] = [], source: String? = nil) -> ClipboardEntry {
    ClipboardEntry(
        date: start,
        kind: .text,
        items: [[.init(type: ClipboardRules.plainText, data: Data(string.utf8))] + extra.map { .init(type: $0.0, data: Data($0.1.utf8)) }],
        source: source
    )
}

private func kind(_ text: String) -> ClipboardSecretKind? {
    ClipboardSecrets.kind(ofText: text)
}

private struct Sample: CustomTestStringConvertible, Sendable {
    let name: String
    let token: String
    let kind: ClipboardSecretKind
    var testDescription: String { name }
}

/// Keys and tokens of services, by how they begin and what follows.
@Suite struct ClipboardServiceTokenTests {
    private static let upper = "Q7RX2MK9WB4TZ6HN"
    private static let hex = "0a1b2c3d4e5f6789"

    private static let samples: [Sample] = [
        Sample(name: "OpenAI project key", token: joined("sk", "-", "proj-", filler(48)), kind: .apiKey),
        Sample(name: "OpenAI key, older form", token: joined("sk", "-", filler(48)), kind: .apiKey),
        Sample(name: "Anthropic key", token: joined("sk", "-", "ant-", "api03-", filler(60)), kind: .apiKey),
        Sample(name: "Stripe live key", token: joined("sk", "_", "live", "_", filler(24)), kind: .apiKey),
        Sample(name: "Stripe test key", token: joined("sk", "_", "test", "_", filler(24)), kind: .apiKey),
        Sample(name: "Stripe restricted live key", token: joined("rk", "_", "live", "_", filler(24)), kind: .apiKey),
        Sample(name: "Stripe restricted test key", token: joined("rk", "_", "test", "_", filler(24)), kind: .apiKey),
        Sample(name: "Stripe webhook secret", token: joined("whsec", "_", filler(32)), kind: .secret),
        Sample(name: "xAI key", token: joined("xai", "-", filler(64)), kind: .apiKey),
        Sample(name: "GitHub personal token", token: joined("ghp", "_", filler(36)), kind: .accessToken),
        Sample(name: "GitHub OAuth token", token: joined("gho", "_", filler(36)), kind: .accessToken),
        Sample(name: "GitHub user token", token: joined("ghu", "_", filler(36)), kind: .accessToken),
        Sample(name: "GitHub server token", token: joined("ghs", "_", filler(36)), kind: .accessToken),
        Sample(name: "GitHub refresh token", token: joined("ghr", "_", filler(36)), kind: .accessToken),
        Sample(name: "GitHub fine-grained token", token: joined("github", "_pat_", filler(22), "_", filler(59)), kind: .accessToken),
        Sample(name: "GitLab token", token: joined("glpat", "-", filler(20)), kind: .accessToken),
        Sample(name: "AWS access key", token: joined("AKIA", filler(16, from: upper)), kind: .apiKey),
        Sample(name: "AWS temporary key", token: joined("ASIA", filler(16, from: upper)), kind: .apiKey),
        Sample(name: "AWS user id", token: joined("AIDA", filler(16, from: upper)), kind: .apiKey),
        Sample(name: "Slack bot token", token: joined("xoxb", "-", "1234567890", "-", "1234567890123", "-", filler(24)), kind: .accessToken),
        Sample(name: "Slack user token", token: joined("xoxp", "-", "1234567890", "-", filler(24)), kind: .accessToken),
        Sample(name: "Slack app token, older", token: joined("xoxa", "-", "2", "-", filler(24)), kind: .accessToken),
        Sample(name: "Slack refresh token", token: joined("xoxr", "-", "1234567890", "-", filler(24)), kind: .accessToken),
        Sample(name: "Slack session token", token: joined("xoxs", "-", "1234567890", "-", filler(24)), kind: .accessToken),
        Sample(name: "Slack app-level token", token: joined("xapp", "-", "1", "-", "A0", filler(20), "-", filler(40)), kind: .accessToken),
        Sample(name: "Google API key", token: joined("AIza", filler(35)), kind: .apiKey),
        Sample(name: "Google OAuth token", token: joined("ya29", ".", filler(60)), kind: .accessToken),
        Sample(name: "npm token", token: joined("npm", "_", filler(36)), kind: .accessToken),
        Sample(name: "PyPI token", token: joined("pypi", "-", filler(70)), kind: .accessToken),
        Sample(name: "Hugging Face token", token: joined("hf", "_", filler(34)), kind: .accessToken),
        Sample(name: "Linear key", token: joined("lin", "_api_", filler(40)), kind: .apiKey),
        Sample(name: "SendGrid key", token: joined("SG", ".", filler(22), ".", filler(43)), kind: .apiKey),
        Sample(name: "DigitalOcean token", token: joined("dop", "_v1_", filler(64, from: hex)), kind: .accessToken),
        Sample(name: "Shopify token", token: joined("shpat", "_", filler(32, from: hex)), kind: .accessToken),
    ]

    @Test(arguments: samples)
    fileprivate func aTokenIsRecognisedOnItsOwn(_ sample: Sample) {
        #expect(kind(sample.token) == sample.kind)
        // With spaces and a line break around it, as it is often copied.
        #expect(kind("  \(sample.token)\n") == sample.kind)
    }

    /// In the middle of other text: a command, a sentence, a line of a file.
    @Test(arguments: samples)
    fileprivate func aTokenIsRecognisedInsideOtherText(_ sample: Sample) {
        #expect(kind("curl --header \"X-Made-Up: \(sample.token)\" https://example.com/v1/things") != nil)
        #expect(kind("Here it is: \(sample.token). Do not share it.") != nil)
        #expect(kind("first line\nsecond line with (\(sample.token))\nthird line") != nil)
    }

    /// The same beginning with too little after it, or in the middle of a word, is not
    /// a token.
    @Test func whatOnlyBeginsLikeATokenIsNotOne() {
        #expect(kind(joined("ghp", "_", filler(12))) == nil)
        #expect(kind(joined("sk", "-", filler(8))) == nil)
        #expect(kind(joined("AKIA", filler(8, from: "Q7RX2MK9"))) == nil)
        #expect(kind(joined("AKIA", filler(16, from: "Q7RX2MK9WB4TZ6HN"), "MORE")) == nil)
        #expect(kind(joined("npm", "_", filler(12))) == nil)
        #expect(kind(joined("hf", "_", filler(12))) == nil)
        #expect(kind(joined("AIza", filler(12))) == nil)
        // Words that happen to hold the letters.
        #expect(kind("task-management-and-risk-assessment-overview-2026") == nil)
        #expect(kind(joined("sk", "-", "learn-style-names-are-long-but-carry-no-digits")) == nil)
        #expect(kind("hf_hub_download(repo_id, filename)") == nil)
        #expect(kind("npm_config_registry=https://registry.example.com") == nil)
        #expect(kind("the desk_live_view_controller_identifier_for_tests") == nil)
        #expect(kind("xoxo-and-best-wishes") == nil)
    }
}

@Suite struct ClipboardPrivateKeyTests {
    private func block(_ algorithm: String, pgp: Bool = false) -> String {
        let name = joined(algorithm, "PRIVATE", " ", "KEY", pgp ? " BLOCK" : "")
        return joined("-----", "BEGIN ", name, "-----", "\n", filler(64), "\n", filler(64), "\n", "-----", "END ", name, "-----", "\n")
    }

    @Test(arguments: ["", "RSA ", "EC ", "DSA ", "OPENSSH ", "ENCRYPTED "])
    func aPrivateKeyInItsArmourIsRecognised(_ algorithm: String) {
        #expect(kind(block(algorithm)) == .privateKey)
        #expect(kind("# made-up notes\n\n" + block(algorithm) + "\nmore notes") == .privateKey)
    }

    @Test func aPGPPrivateKeyBlockIsRecognised() {
        #expect(kind(block("PGP ", pgp: true)) == .privateKey)
    }

    /// An OpenSSH key of the Ed25519 kind is in the same armour as any OpenSSH key.
    @Test func onlyTheFirstLineIsNeeded() {
        #expect(kind(joined("-----", "BEGIN ", "OPENSSH ", "PRIVATE", " ", "KEY", "-----")) == .privateKey)
    }

    @Test func aPublicKeyAndACertificateAreNotSecrets() {
        #expect(kind(joined("-----", "BEGIN ", "PUBLIC", " KEY", "-----", "\n", filler(64))) == nil)
        #expect(kind(joined("-----", "BEGIN ", "CERTIFICATE", "-----", "\n", filler(64))) == nil)
        #expect(kind(joined("ssh-ed25519 ", "AAAA", filler(60), " someone@example.com")) == nil)
        #expect(kind("How to read a PRIVATE KEY file with openssl") == nil)
    }
}

@Suite struct ClipboardJWTAndHeaderTests {
    private var jwt: String {
        joined("eyJ", filler(33), ".", "eyJ", filler(60), ".", filler(43))
    }

    @Test func aJWTIsThreeRunsWithDotsBetween() {
        #expect(kind(jwt) == .jwt)
        #expect(kind("token for the made-up session: \(jwt)") == .jwt)
        // Two runs, or a first run that is no JSON object, is something else.
        #expect(kind(joined("eyJ", filler(33), ".", filler(60))) == nil)
        #expect(kind(joined("abc", filler(33), ".", filler(60), ".", filler(43))) == nil)
        #expect(kind("eyJ.is.short") == nil)
    }

    @Test func anAuthorizationHeaderWithItsValueIsRecognised() {
        #expect(kind("Authorization: Bearer \(filler(40))") == .authHeader)
        #expect(kind("authorization: basic \(filler(24))==") == .authHeader)
        #expect(kind("Authorization: Token \(filler(40))") == .authHeader)
        #expect(kind("curl -H \"Authorization: Bearer \(filler(40))\" https://example.com") == .authHeader)
        #expect(kind("{\"Authorization\": \"Bearer \(filler(40))\"}") == .authHeader)
        // A JWT in a header is a header first.
        #expect(kind("Authorization: Bearer \(jwt)") == .authHeader)
    }

    @Test func aBearerTokenOnItsOwnIsRecognised() {
        #expect(kind("Bearer \(filler(40))") == .authHeader)
        #expect(kind("bearer \(filler(40))") == .authHeader)
    }

    @Test func headersInDocumentationAreNotCredentials() {
        #expect(kind("Authorization: Bearer <token>") == nil)
        #expect(kind("Authorization: Bearer YOUR_API_KEY") == nil)
        #expect(kind("Authorization: Bearer $TOKEN") == nil)
        #expect(kind("Authorization: Bearer ${ACCESS_TOKEN}") == nil)
        #expect(kind("Authorization: Bearer {{token}}") == nil)
        #expect(kind("Authorization: Basic") == nil)
        #expect(kind("Bearer tokens are sent in the Authorization header.") == nil)
        #expect(kind("Bearer authentication-as-described-above") == nil)
        #expect(kind("The bearer of this letter is a friend.") == nil)
    }
}

@Suite struct ClipboardCredentialsURLTests {
    private func address(_ scheme: String, user: String = "made-up-user", host: String = "db.example.com", rest: String = "/sample") -> String {
        joined(scheme, "://", user, ":", "m4de-Up-w0rd", "@", host, rest)
    }

    @Test(arguments: ["postgres", "postgresql", "mysql", "redis", "rediss", "mongodb", "mongodb+srv", "amqp", "https", "http", "ftp", "smtp"])
    func anAddressWithANameAndAPasswordIsRecognised(_ scheme: String) {
        #expect(kind(address(scheme)) == .credentialsURL)
        #expect(kind("connect with \(address(scheme, rest: ":5432/sample?sslmode=require")) today") == .credentialsURL)
    }

    /// Redis has a password and no name.
    @Test func theNameCanBeEmpty() {
        #expect(kind(address("redis", user: "")) == .credentialsURL)
    }

    @Test func aSettingWithSuchAnAddressIsACredentialsURL() {
        #expect(kind("DATABASE_URL=" + address("postgres")) == .credentialsURL)
        #expect(kind("export REDIS_URL=\"" + address("redis", user: "") + "\"") == .credentialsURL)
    }

    @Test(arguments: [
        "https://example.com/guides/setup?ref=newsletter",
        "https://www.example.com:8443/a/b@c",
        "http://localhost:8080",
        "postgres://localhost:5432/sample",
        "mailto:someone@example.com",
        "someone@example.com",
        "ssh://git@example.com/owner/repo.git",
        "git@example.com:owner/repo.git",
        "https://someone@example.com/path",
        "DATABASE_URL=postgres://localhost/sample",
        // Templates and documentation, put together from pieces like everything else here.
        joined("postgres", "://", "user", ":", "password", "@", "localhost:5432/sample"),
        joined("postgres", "://", "USER", ":", "PASSWORD", "@", "HOST:PORT/DATABASE"),
        joined("mysql", "://", "user", ":", "<password>", "@", "localhost/sample"),
        joined("redis", "://", ":", "${REDIS_PASSWORD}", "@", "localhost:6379"),
        joined("https", "://", "user", ":", "your-password", "@", "example.com"),
        "see http://example.com: someone@example.com wrote it",
        "at 10:30 someone@example.com replied",
    ])
    func plainAddressesAndTemplatesAreNot(_ text: String) {
        #expect(kind(text) == nil, "\(text)")
    }
}

/// Lines that give a value to a name which says that the value is a secret.
@Suite struct ClipboardSecretAssignmentTests {
    private let word = joined("m4de", "-Up-", "w0rd")

    @Test func settingsFilesAndShellExportsAreRecognised() {
        #expect(kind("DB_PASSWORD=\(word)") == .password)
        #expect(kind("PASSWORD=\(word)") == .password)
        #expect(kind("MYSQL_PWD=\(word)") == .password)
        #expect(kind("SMTP_PASSWD=\(word)") == .password)
        #expect(kind("DB_PASS=\(word)") == .password)
        #expect(kind("export API_KEY=\"\(filler(24))\"") == .apiKey)
        #expect(kind("export APIKEY='\(filler(24))'") == .apiKey)
        #expect(kind("SERVICE_ACCESS_KEY=\(filler(24))") == .apiKey)
        #expect(kind("SERVICE_SECRET_ACCESS_KEY=\(filler(40))") == .apiKey)
        #expect(kind("SERVICE_PRIVATE_KEY=\(filler(40))") == .privateKey)
        #expect(kind("AUTH_TOKEN=\(filler(24))") == .accessToken)
        #expect(kind("ACCESS_TOKEN=\(filler(24))") == .accessToken)
        #expect(kind("REFRESH_TOKEN=\(filler(24))") == .accessToken)
        #expect(kind("SERVICE_TOKEN=\(filler(24))") == .accessToken)
        #expect(kind("CLIENT_SECRET=\(filler(24))") == .secret)
        #expect(kind("SESSION_SECRET=\(filler(24))") == .secret)
        #expect(kind("SIGNING_KEY=\(filler(24))") == .secret)
        // Letters alone are a value too where a file of settings assigns them.
        #expect(kind("PASSWORD=madeupword") == .password)
    }

    @Test func aLineAmongOthersIsEnough() {
        let file = """
        # made-up settings
        NODE_ENV=production
        PORT=8080

        DB_HOST=db.example.com
        DB_PASSWORD=\(word)
        LOG_LEVEL=info
        """
        #expect(kind(file) == .password)
    }

    @Test func jsonYAMLAndCodeWithAValueWrittenOutAreRecognised() {
        #expect(kind("  \"client_secret\": \"\(filler(24))\",") == .secret)
        #expect(kind("{\n  \"apiKey\": \"\(filler(24))\"\n}") == .apiKey)
        #expect(kind("password: \"\(word)\"") == .password)
        #expect(kind("password: Hunter2abc") == .password)
        #expect(kind("Password: Hunter2abc") == .password)
        #expect(kind("const authToken = '\(filler(24))';") == .accessToken)
        #expect(kind("let apiKey = \"\(filler(24))\"") == .apiKey)
        #expect(kind("api_key = \"\(filler(24))\"  # made-up") == .apiKey)
        #expect(kind("apikey=AbC123xyz789") == .apiKey)
    }

    /// Empty values, stand-ins and switches are not secrets.
    @Test(arguments: [
        "API_KEY=",
        "API_KEY=\"\"",
        "API_KEY=your-api-key",
        "API_KEY=YOUR_API_KEY_HERE",
        "TOKEN=<token>",
        "SECRET=${SECRET}",
        "SECRET=$SECRET",
        "SECRET={{ secret }}",
        "PASSWORD=changeme",
        "PASSWORD=xxx",
        "PASSWORD=xxxxxxxx",
        "PASSWORD=********",
        "PASSWORD=example",
        "PASSWORD=placeholder",
        "PASSWORD=password",
        "REQUIRE_PASSWORD=true",
        "USE_TOKEN=false",
        "API_KEY=null",
        "API_KEY=...",
        "DB_PASSWORD=abc",
        "\"password\": \"\"",
        "\"password\": \"<your password>\"",
        "password: REDACTED",
    ])
    func standInsAreNotSecrets(_ text: String) {
        #expect(kind(text) == nil, "\(text)")
    }

    /// Code that names a secret and does not write one out.
    @Test(arguments: [
        "let token = try await fetchToken()",
        "password = input(\"Password: \")",
        "self.password = password",
        "token = response.token",
        "token=args.token",
        "const password = req.body.password;",
        "password: string;",
        "password: String",
        "password: z.string().min(8),",
        "apiKey: process.env.API_KEY,",
        "api_key = os.environ[\"API_KEY\"]",
        "secret = settings.SECRET",
        "if password == \"\" {",
        "token => token.value",
        "password := readPassword()",
        "max_tokens: 4096",
        "MAX_TOKENS=4096",
        "TOKEN_LIMIT=1000",
        "password_min_length = 8",
        "PASSWORD_MIN_LENGTH=12",
        "SECRET_SANTA=true",
        "tokenizer = Tokenizer(vocabulary)",
        "passwordLabel.text = \"Password\"",
        "placeholder=\"Password\"",
        "type=\"password\"",
        "name: token",
        "key: value1234",
        "KEYBOARD_LAYOUT=us101",
        "primary_key = \"id1234\"",
        "public_key = \"abc123def456\"",
        "pass",
        "Token: abc123 is no longer valid",
    ])
    func codeWithoutASecretWrittenOutIsNotOne(_ text: String) {
        #expect(kind(text) == nil, "\(text)")
    }

    @Test func aNameIsReadByItsWords() {
        #expect(ClipboardSecrets.words(ofName: "DB_PASSWORD") == ["db", "password"])
        #expect(ClipboardSecrets.words(ofName: "apiKey") == ["api", "key"])
        #expect(ClipboardSecrets.words(ofName: "APIKey") == ["api", "key"])
        #expect(ClipboardSecrets.words(ofName: "client.secret-key2") == ["client", "secret", "key2"])
        #expect(ClipboardSecrets.words(ofName: "passwordLabel") == ["password", "label"])
        #expect(ClipboardSecrets.words(ofName: "max_tokens") == ["max", "tokens"])

        #expect(ClipboardSecrets.secretKind(ofName: "DB_PASSWORD") == .password)
        #expect(ClipboardSecrets.secretKind(ofName: "refreshToken") == .accessToken)
        #expect(ClipboardSecrets.secretKind(ofName: "API_KEY") == .apiKey)
        #expect(ClipboardSecrets.secretKind(ofName: "apikey") == .apiKey)
        #expect(ClipboardSecrets.secretKind(ofName: "PRIVATE_KEY") == .privateKey)
        #expect(ClipboardSecrets.secretKind(ofName: "CLIENT_SECRET") == .secret)
        #expect(ClipboardSecrets.secretKind(ofName: "DB_PASS") == .password)
        // "pass" is short for password only as settings write it.
        #expect(ClipboardSecrets.secretKind(ofName: "pass") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "KEY") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "PUBLIC_KEY") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "max_tokens") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "TOKEN_LIMIT") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "ACCESS_KEY_ID") == nil)
        #expect(ClipboardSecrets.secretKind(ofName: "") == nil)
    }

    @Test func whatStandsInForASecretIsKnown() {
        for standIn in ["", "  ", "<token>", "${VAR}", "$VAR", "$(pass show x)", "{{ token }}", "%PASSWORD%", "your-api-key", "changeme", "xxx", "XXXX-XXXX", "****", "example", "placeholder", "true", "False", "null", "None", "password", "…", "..."] {
            #expect(ClipboardSecrets.isPlaceholder(standIn), "\(standIn)")
        }
        for value in ["Hunter2abc", filler(24), "m4de-Up-w0rd", "p@ss!"] {
            #expect(!ClipboardSecrets.isPlaceholder(value), "\(value)")
        }
    }
}

/// What is no credential at all.
@Suite struct ClipboardNotASecretTests {
    @Test(arguments: [
        "The quick brown fox jumps over the lazy dog.",
        "Ask the made-up plumber about the estimate\nand whether Tuesday still works",
        "Meeting moved to 3 pm. Bring the keys to the office and the password hint sheet.",
        "/Users/sample/Projects/app/Sources/Token.swift",
        "~/Library/Application Support/Sample/secret-notes.txt",
        "123e4567-e89b-12d3-a456-426614174000",
        "9fceb02d0ae598e95dc970b74767f19372d61af8",
        "9fceb02",
        "#FF9F0A",
        "rgb(255, 159, 10)",
        "+1 (555) 010-0199",
        "4111 1111 1111 1111",
        "func greet(_ name: String) -> String {\n    return \"Hello, \\(name)!\"\n}",
        "SELECT id, name FROM users WHERE token IS NOT NULL;",
        "git commit -m \"Rotate the API key and update the docs\"",
        "ssh-keygen -t ed25519 -C \"someone@example.com\"",
        "https://example.com/reset-password?step=2",
        "",
        "   \n",
    ])
    func ordinaryCopiesAreNotCredentials(_ text: String) {
        #expect(kind(text) == nil, "\(text)")
    }

    @Test func aLongOrdinaryTextIsNotACredential() {
        let prose = String(repeating: "A made-up sentence about arranging windows, with a key point or two.\n", count: 4_000)
        #expect(kind(prose) == nil)
    }
}

/// An entry as a whole: its text, the address of a link, and where it came from.
@Suite struct ClipboardSecretEntryTests {
    private let token = joined("ghp", "_", filler(36))

    @Test func theTextBehindFormattingIsWhatIsLookedAt() {
        let rich = text(token, extra: [("public.rtf", "{\\rtf1 made-up}"), ("public.html", "<b>made-up</b>")])
        #expect(ClipboardSecrets.kind(of: rich) == .accessToken)
        // Markup alone holds nothing that is looked at.
        let markup = text("made-up words", extra: [("public.html", "<b>\(token)</b>")])
        #expect(ClipboardSecrets.kind(of: markup) == nil)
    }

    @Test func theAddressOfACopiedLinkIsLookedAtToo() {
        let address = joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "example.com", "/sample")
        let link = text("A made-up page", extra: [("public.url", address), ("public.url-name", "A made-up page")])
        #expect(ClipboardSecrets.kind(of: link) == .credentialsURL)
        let plain = text("A made-up page", extra: [("public.url", "https://example.com/sample")])
        #expect(ClipboardSecrets.kind(of: plain) == nil)
    }

    @Test func picturesAndFilesAreNotLookedAt() {
        let picture = ClipboardEntry(date: start, kind: .image, items: [[.init(type: "public.png", data: Data(token.utf8))]])
        #expect(ClipboardSecrets.kind(of: picture) == nil)
        let file = ClipboardEntry(date: start, kind: .files, items: [[
            .init(type: ClipboardRules.fileURL, data: URL(fileURLWithPath: "/Volumes/Sample/\(token).txt").dataRepresentation),
        ]], source: "com.1password.1password")
        #expect(ClipboardSecrets.kind(of: file) == nil)
    }

    /// Past the first megabyte a text is not looked at.
    @Test func onlyTheBeginningOfAVeryLongTextIsLookedAt() {
        let line = "made-up words and nothing else on this line\n"
        let before = String(repeating: line, count: ClipboardSecrets.inspectedBytes / line.utf8.count + 10)
        #expect(ClipboardSecrets.kind(of: text(before + token)) == nil)
        #expect(ClipboardSecrets.kind(of: text(token + "\n" + before)) == .accessToken)
    }

    /// Text copied in a password manager that arrives without the mark such an app
    /// puts on its copies is a password, whatever it looks like.
    @Test(arguments: [
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword7-helper", "com.bitwarden.desktop",
        "org.keepassxc.keepassxc", "com.dashlane.dashlanephonefinal", "com.lastpass.LastPass", "com.apple.Passwords",
        "com.apple.keychainaccess", "in.sinew.Enpass-Desktop", "com.markmcguill.strongbox.mac", "me.proton.pass.electron",
    ])
    func textFromAPasswordManagerIsAPassword(_ source: String) {
        #expect(ClipboardSecrets.isPasswordManager(source))
        #expect(ClipboardSecrets.kind(of: text("madeupword", source: source)) == .password)
        // What it is recognised as by its shape says more, and wins.
        #expect(ClipboardSecrets.kind(of: text(token, source: source)) == .accessToken)
    }

    @Test func otherAppsAreNotPasswordManagers() {
        for source in ["com.apple.Safari", "com.apple.Notes", "com.apple.Terminal", "com.example.onepassword", ""] {
            #expect(!ClipboardSecrets.isPasswordManager(source))
        }
        #expect(ClipboardSecrets.kind(of: text("madeupword", source: "com.apple.Notes")) == nil)
        #expect(ClipboardSecrets.kind(of: text("madeupword")) == nil)
    }

    /// Sentence case, as a row shows them: no label in capitals but for abbreviations.
    @Test func theKindsReadAsAFewWords() {
        #expect(ClipboardSecretKind.allCases.map(\.label) == [
            "Private key", "API key", "Access token", "JWT", "Auth header", "Credentials URL", "Password", "Secret",
        ])
        for label in ClipboardSecretKind.allCases.map(\.label) {
            let words = label.split(separator: " ")
            // Only the first word begins with a capital, apart from abbreviations.
            for word in words.dropFirst() where !["URL", "JWT", "API"].contains(String(word)) {
                #expect(word == word.lowercased(), "\(label)")
            }
        }
    }
}

/// A hidden entry: what it is called, how it is found, and whose word counts.
@Suite struct ClipboardHiddenEntryTests {
    private let token = joined("ghp", "_", filler(36))

    private func recognised(_ string: String, extra: [(String, String)] = []) -> ClipboardEntry {
        var entry = text(string, extra: extra)
        entry.secret = ClipboardSecrets.kind(of: entry)
        return entry
    }

    /// Every run of five characters of the secret, to look for in what is shown.
    private func pieces(of secret: String) -> [String] {
        let characters = Array(secret)
        guard characters.count >= 5 else {
            return [secret]
        }
        return (0...(characters.count - 5)).map { String(characters[$0..<($0 + 5)]) }
    }

    @Test func aRecognisedCredentialIsHiddenUnlessTheUserSaysOtherwise() {
        var entry = recognised(token)
        #expect(entry.secret == .accessToken)
        #expect(entry.isHidden)
        #expect(entry.hiddenKind == .accessToken)

        entry.isHiddenByUser = false
        #expect(!entry.isHidden)
        #expect(entry.hiddenKind == nil)

        var ordinary = recognised("made-up words")
        #expect(!ordinary.isHidden)
        ordinary.isHiddenByUser = true
        #expect(ordinary.isHidden)
        // Hidden by hand, it is a secret of no particular kind.
        #expect(ordinary.hiddenKind == .secret)
    }

    @Test func aHiddenEntryIsDescribedByNothingItHolds() {
        let address = joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "db.example.com", "/sample")
        for (entry, kind) in [
            (recognised(token), "Access token, 40 characters"),
            (recognised(address), "Credentials URL, \(address.count) characters"),
            (recognised("#FF9F0A"), nil),
        ] {
            var entry = entry
            if kind == nil {
                entry.isHiddenByUser = true
            }
            let readings = ClipboardSummary.readings(of: entry, home: "/Users/sample")
            #expect(readings.count == 1)
            #expect(readings[0].flavor == .hidden)
            #expect(readings[0].title == ClipboardSummary.hiddenTitle)
            #expect(readings[0].kind == kind ?? "Secret, 7 characters")
            let shown = readings[0].title + " " + readings[0].kind + " " + ClipboardSearch.text(of: entry)
            for piece in pieces(of: entry.text ?? "") {
                #expect(!shown.lowercased().contains(piece.lowercased()), "\(piece)")
            }
            #expect(!shown.contains("example.com"))
        }
        // The title says nothing, not even how long the entry is.
        #expect(ClipboardSummary.hiddenTitle == String(repeating: "•", count: 12))
    }

    @Test func hiddenFilesAndPicturesSayOnlyHowMany() {
        var file = ClipboardEntry(date: start, kind: .files, items: [
            [.init(type: ClipboardRules.fileURL, data: URL(fileURLWithPath: "/Volumes/Sample/Payroll.pdf").dataRepresentation)],
            [.init(type: ClipboardRules.fileURL, data: URL(fileURLWithPath: "/Volumes/Sample/Budget.numbers").dataRepresentation)],
        ])
        file.isHiddenByUser = true
        let summary = ClipboardSummary(file, home: nil)
        #expect(summary.flavor == .hidden)
        #expect(summary.kind == "Secret, 2 files")
        #expect(!ClipboardSearch.text(of: file).contains("payroll"))

        var picture = ClipboardEntry(date: start, kind: .image, items: [[.init(type: "public.png", data: Data(count: 8))]])
        picture.isHiddenByUser = true
        #expect(ClipboardSummary(picture).kind == "Secret, a picture")
        #expect(ClipboardSummary(picture).title == ClipboardSummary.hiddenTitle)
    }

    /// A hidden entry is found by what it is, never by what it holds.
    @Test func aHiddenEntryIsSearchedByWhatItIsOnly() {
        let entry = recognised(token)
        let searched = ClipboardSearch.text(of: entry)
        #expect(searched == "credential secret hidden access token")
        for words in [["credential"], ["secret"], ["hidden"], ["access", "token"], ["cred"]] {
            #expect(ClipboardSearch.matches(searched, words: words))
        }
        for piece in pieces(of: token) {
            #expect(!ClipboardSearch.matches(searched, words: ClipboardSearch.words(of: piece)), "\(piece)")
        }
        #expect(!ClipboardSearch.matches(searched, words: ["ghp"]))

        // Shown by the user's word, it is searched like any text.
        var shown = entry
        shown.isHiddenByUser = false
        #expect(ClipboardSearch.matches(ClipboardSearch.text(of: shown), words: ["ghp"]))
        #expect(ClipboardSummary(shown).flavor == .text)
    }

    @Test func theDigestOfAHiddenEntryHoldsNothingOfIt() {
        let digest = ClipboardDigest(recognised(token), home: nil)
        #expect(digest.readings.map(\.flavor) == [.hidden])
        #expect(digest.searchText == "credential secret hidden access token")
    }

    /// Two hidden links do not make each other say more: there is nothing more to say.
    @Test func hiddenEntriesAreNotToldApartByTheirAddresses() {
        let first = recognised(joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "example.com", "/a/b/c?id=1"))
        let second = recognised(joined("https", "://", "made-up-user", ":", "m4de-Up-w0rd", "@", "example.com", "/a/b/c?id=2"))
        let plain = text("https://example.com/a/b/c?id=3")
        let rows = ClipboardSummary.tellingApart([first, second, plain])
        #expect(rows[0] == rows[1])
        #expect(rows[0].flavor == .hidden)
        // The link that is shown is not made to say more by the hidden ones.
        #expect(rows[2].title == "example.com › a/b/c")
    }

    @Test func theHistoryTakesTheUsersWordAndKeepsItThroughARepeatedCopy() {
        var history = ClipboardHistory()
        var ordinary = text("made-up words")
        ordinary.date = start
        history.add(ordinary)
        history.add(recognised(token))
        #expect(history.entries.map(\.isHidden) == [true, false])

        let hidOrdinary = history.setHidden(true, id: ordinary.id)
        let showedToken = history.setHidden(false, id: history.entries[0].id)
        let foundNoSuchEntry = history.setHidden(true, id: UUID())
        #expect(hidOrdinary)
        #expect(showedToken)
        #expect(!foundNoSuchEntry)
        #expect(history.entries.map(\.isHidden) == [false, true])

        // Copied again, each keeps what the user said about it.
        var again = recognised(token)
        again.date = start.addingTimeInterval(60)
        #expect(history.add(again) == .movedToTop)
        #expect(history.entries.first?.isHidden == false)
        #expect(history.add(text("made-up words")) == .movedToTop)
        #expect(history.entries.first?.isHidden == true)
    }

    @Test func whatWasRecognisedAndTheUsersWordAreEncodedAndOptional() throws {
        var entry = recognised(token)
        entry.isHiddenByUser = false
        let decoded = try JSONDecoder().decode(ClipboardEntry.self, from: JSONEncoder().encode(entry))
        #expect(decoded == entry)
        #expect(decoded.secret == .accessToken)
        #expect(decoded.isHiddenByUser == false)

        // An entry encoded without the two fields is an ordinary entry.
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(text("made-up"))) as? [String: Any])
        object["secret"] = nil
        object["isHiddenByUser"] = nil
        let plain = try JSONDecoder().decode(ClipboardEntry.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(plain.secret == nil)
        #expect(!plain.isHidden)
    }

    /// A hidden entry is pasted as what it is: its text, with nothing changed.
    @Test func aHiddenEntryStillHoldsAndGivesItsText() {
        let entry = recognised(token, extra: [("public.rtf", "{\\rtf1 made-up}")])
        #expect(entry.text == token)
        #expect(entry.plainText == token)
        #expect(entry.asPlainText?.text == token)
        #expect(entry.items[0].map(\.type) == [ClipboardRules.plainText, "public.rtf"])
    }
}
