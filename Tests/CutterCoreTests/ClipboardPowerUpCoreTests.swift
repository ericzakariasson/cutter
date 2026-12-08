import Foundation
import Testing

@testable import CutterCore

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// A made-up text entry copied `second` seconds after the start.
private func text(_ string: String, second: TimeInterval = 0, extra: [(String, String)] = []) -> ClipboardEntry {
    ClipboardEntry(
        date: start.addingTimeInterval(second),
        kind: .text,
        items: [[.init(type: ClipboardRules.plainText, data: Data(string.utf8))] + extra.map { .init(type: $0.0, data: Data($0.1.utf8)) }]
    )
}

private func files(_ paths: [String]) -> ClipboardEntry {
    ClipboardEntry(date: start, kind: .files, items: paths.map { path in
        [.init(type: ClipboardRules.fileURL, data: URL(fileURLWithPath: path).dataRepresentation)]
    })
}

private func picture(bytes: Int = 4) -> ClipboardEntry {
    ClipboardEntry(date: start, kind: .image, items: [[.init(type: "public.png", data: Data(count: bytes))]])
}

/// Pinned entries: first in the history, in the order they were pinned, and kept when
/// the history is cleared.
@Suite struct ClipboardPinTests {
    private func history(_ texts: [String], limits: ClipboardHistory.Limits = .init()) -> ClipboardHistory {
        var history = ClipboardHistory(limits: limits)
        for (index, string) in texts.enumerated() {
            history.add(text(string, second: TimeInterval(index + 1)))
        }
        return history
    }

    private func id(_ string: String, in history: ClipboardHistory) -> ClipboardEntry.ID {
        history.entries.first { $0.text == string }!.id
    }

    @Test func aPinnedEntryGoesAboveTheOthersBelowEarlierPins() {
        var history = history(["one", "two", "three", "four"])
        #expect(history.togglePin(id: id("two", in: history)) == .pinned)
        #expect(history.entries.map(\.text) == ["two", "four", "three", "one"])
        #expect(history.pinnedCount == 1)

        #expect(history.togglePin(id: id("four", in: history)) == .pinned)
        // The first pin keeps the first place.
        #expect(history.entries.map(\.text) == ["two", "four", "three", "one"])
        #expect(history.entries.map(\.isPinned) == [true, true, false, false])
        #expect(history.pinnedCount == 2)
    }

    @Test func newCopiesGoBelowThePins() {
        var history = history(["one", "two"])
        history.togglePin(id: id("one", in: history))
        history.add(text("three", second: 3))
        #expect(history.entries.map(\.text) == ["one", "three", "two"])
        // A copy never arrives pinned.
        var pinned = text("four", second: 4)
        pinned.isPinned = true
        history.add(pinned)
        #expect(history.entries.map(\.isPinned) == [true, false, false, false])
    }

    /// A pinned entry copied again, or pasted from the history, keeps its place: the
    /// number it is pasted by does not change under the user.
    @Test func aPinnedEntryUsedAgainStaysWhereItIs() {
        var history = history(["one", "two", "three"])
        history.togglePin(id: id("one", in: history))
        history.togglePin(id: id("two", in: history))

        #expect(history.add(text("two", second: 9)) == .movedToTop)
        #expect(history.entries.map(\.text) == ["one", "two", "three"])
        #expect(history.entries[1].date == start.addingTimeInterval(9))
        #expect(history.entries[1].isPinned)

        history.moveToTop(id: id("two", in: history), date: start.addingTimeInterval(12))
        #expect(history.entries.map(\.text) == ["one", "two", "three"])
    }

    @Test func anEntryThatIsNotPinnedStillMovesToTheTopOfTheOthers() {
        var history = history(["one", "two", "three"])
        history.togglePin(id: id("three", in: history))
        history.moveToTop(id: id("one", in: history), date: start.addingTimeInterval(20))
        #expect(history.entries.map(\.text) == ["three", "one", "two"])
        #expect(history.add(text("two", second: 30)) == .movedToTop)
        #expect(history.entries.map(\.text) == ["three", "two", "one"])
    }

    /// Let go of, an entry is among the others again where its date puts it.
    @Test func anUnpinnedEntryGoesBackWhereItsDatePutsIt() {
        var history = history(["one", "two", "three", "four"])
        history.togglePin(id: id("two", in: history))
        #expect(history.togglePin(id: id("two", in: history)) == .unpinned)
        #expect(history.entries.map(\.text) == ["four", "three", "two", "one"])
        #expect(history.pinnedCount == 0)

        // The oldest of all goes back to the end; the newest to the top.
        history.togglePin(id: id("one", in: history))
        history.togglePin(id: id("one", in: history))
        #expect(history.entries.map(\.text) == ["four", "three", "two", "one"])
        history.togglePin(id: id("four", in: history))
        history.togglePin(id: id("four", in: history))
        #expect(history.entries.map(\.text) == ["four", "three", "two", "one"])
    }

    @Test func clearingKeepsWhatIsPinned() {
        var history = history(["one", "two", "three"])
        history.togglePin(id: id("two", in: history))
        history.clear()
        #expect(history.entries.map(\.text) == ["two"])
        // Removing takes a pinned entry out like any other.
        history.remove(id: id("two", in: history))
        #expect(history.entries.isEmpty)
        // With nothing pinned, clearing empties the history.
        var plain = self.history(["one", "two"])
        plain.clear()
        #expect(plain.entries.isEmpty)
    }

    /// The limits take the oldest entries that are not pinned. A pinned entry is never
    /// given up, and neither is the copy just made.
    @Test func theLimitsSpareWhatIsPinnedAndTheNewestCopy() {
        var history = history(["one", "two", "three"], limits: .init(entries: 3))
        history.togglePin(id: id("one", in: history))
        history.add(text("four", second: 4))
        #expect(history.entries.map(\.text) == ["one", "four", "three"])
        history.togglePin(id: id("three", in: history))
        history.togglePin(id: id("four", in: history))
        // All three places are pinned: a new copy is kept all the same, alone.
        history.add(text("five", second: 5))
        #expect(history.entries.map(\.text) == ["one", "three", "four", "five"])
        history.add(text("six", second: 6))
        #expect(history.entries.map(\.text) == ["one", "three", "four", "six"])
    }

    @Test func noMoreCanBePinnedThanTheHistoryHolds() {
        var history = history(["one", "two", "three"], limits: .init(entries: 2))
        #expect(history.entries.map(\.text) == ["three", "two"])
        #expect(history.togglePin(id: id("two", in: history)) == .pinned)
        #expect(history.togglePin(id: id("three", in: history)) == .pinned)
        history.add(text("four", second: 4))
        #expect(history.togglePin(id: id("four", in: history)) == .tooMany)
        #expect(history.pinnedCount == 2)

        // Nor more bytes.
        var small = ClipboardHistory(limits: .init(entries: 10, bytesPerEntry: 10, bytesInAll: 12))
        small.add(text("12345678", second: 1))
        small.add(text("abcdefgh", second: 2))
        #expect(small.entries.map(\.text) == ["abcdefgh"])
        small.togglePin(id: small.entries[0].id)
        small.add(text("ABCDEFGH", second: 3))
        #expect(small.togglePin(id: small.entries[1].id) == .tooMany)
        #expect(small.togglePin(id: UUID()) == .notFound)
    }

    @Test func whetherAnEntryIsPinnedIsEncodedAndAnEntryWithoutTheFieldReadsAsNotPinned() throws {
        var history = history(["one", "two"])
        history.togglePin(id: id("one", in: history))
        let data = try JSONEncoder().encode(history)
        #expect(try JSONDecoder().decode(ClipboardHistory.self, from: data) == history)

        // An entry encoded without the field. Nothing writes entries anywhere; this
        // is the encoded form staying open to it.
        let entry = text("made-up")
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        object["isPinned"] = nil
        let old = try JSONDecoder().decode(ClipboardEntry.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!old.isPinned)
        #expect(old.text == "made-up")
    }
}

/// An entry as text alone.
@Suite struct ClipboardPlainTextTests {
    @Test func aTextEntryAsPlainTextHoldsOnlyItsText() throws {
        let rich = text("made-up words", extra: [("public.rtf", "{\\rtf1 made-up}"), ("public.html", "<b>made-up</b>"), ("public.url", "https://example.com")])
        let plain = try #require(rich.asPlainText)
        #expect(plain.items == [[.init(type: ClipboardRules.plainText, data: Data("made-up words".utf8))]])
        #expect(plain.id == rich.id)
        #expect(plain.kind == .text)
    }

    @Test func copiedFilesAsPlainTextAreTheirPaths() throws {
        let entry = files(["/Volumes/Sample/One.txt", "/Volumes/Sample/Two words.pdf"])
        #expect(entry.plainText == "/Volumes/Sample/One.txt\n/Volumes/Sample/Two words.pdf")
        let plain = try #require(entry.asPlainText)
        #expect(plain.kind == .text)
        #expect(plain.text == "/Volumes/Sample/One.txt\n/Volumes/Sample/Two words.pdf")
    }

    @Test func aPictureHasNoPlainText() {
        #expect(picture().plainText == nil)
        #expect(picture().asPlainText == nil)
    }

    /// The beginning of a long text, without reading the rest.
    @Test func theBeginningOfATextCanBeReadOnItsOwn() {
        let short = text("made-up")
        #expect(short.textPrefix(maxBytes: 100).text == "made-up")
        #expect(short.textPrefix(maxBytes: 100).isWhole)
        #expect(short.textPrefix(maxBytes: 7).isWhole)

        let long = text(String(repeating: "abcdefghij", count: 50))
        let prefix = long.textPrefix(maxBytes: 25)
        #expect(prefix.text == "abcdefghijabcdefghijabcde")
        #expect(!prefix.isWhole)

        // A character cut in two is left out, not shown as a mark.
        let accented = text("ééééé")
        #expect(accented.textPrefix(maxBytes: 5).text == "éé")
        #expect(!accented.textPrefix(maxBytes: 5).isWhole)

        // Several items read as lines, like the whole text does.
        var two = text("one")
        two.items.append([.init(type: ClipboardRules.plainText, data: Data("two".utf8))])
        #expect(two.textPrefix(maxBytes: 100).text == two.text)
        #expect(picture().textPrefix(maxBytes: 100).text.isEmpty)
    }
}

@Suite struct ClipboardPowerUpRulesTests {
    private let text = "public.utf8-plain-text"
    private let file = "public.file-url"

    /// A picture file put on the clipboard to paste as a picture where pictures go and
    /// as a file in Finder: both are kept.
    @Test func oneCopiedFileKeepsThePictureThatComesWithIt() throws {
        let plan = try #require(ClipboardRules.plan(for: [[file, "public.png", text, "com.example.private"]]))
        #expect(plan.kind == .files)
        #expect(plan.types == [[file, "public.png"]])
        // Of several formats of the picture, one.
        let tiff = try #require(ClipboardRules.plan(for: [[file, "public.tiff", "public.png"]]))
        #expect(tiff.types == [[file, "public.png"]])
        // Without a picture it is the reference alone, as before.
        #expect(try #require(ClipboardRules.plan(for: [[file, text]])).types == [[file]])
    }

    @Test func severalCopiedFilesAreKeptAsReferencesOnly() throws {
        let plan = try #require(ClipboardRules.plan(for: [[file, "public.png"], [file, "public.png"], ["public.png"]]))
        #expect(plan.kind == .files)
        #expect(plan.types == [[file], [file], []])
    }

    /// Text that says nothing, offered with a picture, is not what was copied.
    @Test func aPictureOfferedWithBlankTextIsAPicture() throws {
        let offered = [[text, "public.html", "public.tiff"]]
        #expect(ClipboardRules.offersTextAndPicture(offered))
        let blank = try #require(ClipboardRules.plan(for: offered, textIsBlank: true))
        #expect(blank.kind == .image)
        #expect(blank.types == [["public.tiff"]])
        // Text that says something still comes first.
        let said = try #require(ClipboardRules.plan(for: offered, textIsBlank: false))
        #expect(said.kind == .text)
        #expect(said.types == [[text, "public.html"]])
    }

    @Test func blankTextWithoutAPictureIsStillText() throws {
        #expect(!ClipboardRules.offersTextAndPicture([[text]]))
        #expect(!ClipboardRules.offersTextAndPicture([["public.png"]]))
        #expect(!ClipboardRules.offersTextAndPicture([[file, text, "public.png"]]))
        #expect(try #require(ClipboardRules.plan(for: [[text]], textIsBlank: true)).kind == .text)
    }

    @Test func textThatSaysNothingIsBlank() {
        for blank in ["", " ", "\n\t  \r\n", "\u{FFFC}", " \u{FFFC}\n\u{FFFC} ", "\u{200B}\u{FEFF}", "\u{00A0}"] {
            #expect(ClipboardRules.isBlank(blank), "\(blank.unicodeScalars.map(\.value))")
        }
        for said in ["a", " . ", "\u{FFFC}x", "0"] {
            #expect(!ClipboardRules.isBlank(said))
        }
    }
}

/// Finding entries by what was typed.
@Suite struct ClipboardSearchTests {
    @Test func whatIsTypedIsTakenAsWordsWithoutCaseOrAccents() {
        #expect(ClipboardSearch.words(of: "  Made-Up   WORDS ") == ["made-up", "words"])
        #expect(ClipboardSearch.words(of: "Café Ünïcode") == ["cafe", "unicode"])
        #expect(ClipboardSearch.words(of: "").isEmpty)
        #expect(ClipboardSearch.words(of: "   ").isEmpty)
        #expect(ClipboardSearch.fold("ÀÉÎõü ＡＢＣ") == "aeiou abc")
    }

    @Test func everyWordHasToBeThereInAnyOrder() {
        let text = ClipboardSearch.fold("A Made-up sentence\nwith a Second line")
        #expect(ClipboardSearch.matches(text, words: ["made"]))
        #expect(ClipboardSearch.matches(text, words: ["second", "made-up"]))
        #expect(ClipboardSearch.matches(text, words: ["ine", "sent"]))
        #expect(!ClipboardSearch.matches(text, words: ["made", "third"]))
        // Nothing typed matches everything.
        #expect(ClipboardSearch.matches(text, words: []))
        #expect(ClipboardSearch.matches("", words: []))
    }

    /// The whole text is searched, not only the line a row shows.
    @Test func aTextEntryIsSearchedInFull() {
        let entry = text("First line\n\nand far below, the Made-Up WORD", extra: [("public.html", "<b>markup-only</b>")])
        let searched = ClipboardSearch.text(of: entry)
        #expect(ClipboardSearch.matches(searched, words: ["word"]))
        #expect(ClipboardSearch.matches(searched, words: ["first", "below"]))
        // The formatting kept with the text is not searched.
        #expect(!ClipboardSearch.matches(searched, words: ["markup-only"]))
    }

    @Test func aLinkIsFoundByItsAddressAndByItsName() {
        let link = text("A made-up page", extra: [("public.url", "https://example.com/guides/setup"), ("public.url-name", "The Linked Words")])
        let searched = ClipboardSearch.text(of: link)
        #expect(ClipboardSearch.matches(searched, words: ["example.com"]))
        #expect(ClipboardSearch.matches(searched, words: ["guides/setup"]))
        #expect(ClipboardSearch.matches(searched, words: ["linked"]))
        #expect(ClipboardSearch.matches(searched, words: ["page"]))
        // An address that is the text itself is there once.
        let plain = text("https://example.org/a", extra: [("public.url", "https://example.org/a")])
        #expect(ClipboardSearch.text(of: plain) == "https://example.org/a")
    }

    @Test func filesAreFoundByTheirNamesAndAPictureByNothingOfItsOwn() {
        let searched = ClipboardSearch.text(of: files(["/Volumes/Sample/Folder/Quarterly Plan.pdf", "/Volumes/Sample/Folder/Notes.txt"]))
        #expect(ClipboardSearch.matches(searched, words: ["quarterly"]))
        #expect(ClipboardSearch.matches(searched, words: ["notes.txt"]))
        // The names, not the folders.
        #expect(!ClipboardSearch.matches(searched, words: ["folder"]))
        #expect(ClipboardSearch.text(of: picture()).isEmpty)
    }

    @Test func aDigestHoldsHowAnEntryIsDescribedAndSearched() {
        let entry = text("https://example.com/a/b")
        let digest = ClipboardDigest(entry, home: nil)
        #expect(digest.readings == ClipboardSummary.readings(of: entry))
        #expect(digest.searchText == "https://example.com/a/b")
        let copied = ClipboardDigest(files(["/Users/sample/Desktop/One.txt"]), home: "/Users/sample")
        #expect(copied.readings.first?.kind == "File in ~/Desktop")
    }
}

/// Whether text reads as code. A guess; these are the cases it is meant for.
@Suite struct ClipboardCodeTests {
    @Test(arguments: [
        "{\n    // a made-up function\n    func greet(_ name: String) -> String {\n        return \"Hello\"\n    }\n}",
        "let total = items.count",
        "$ swift build -c release",
        "if (a == b) {\n  run();\n}",
        "<div class=\"made-up\">\n  <p>words</p>\n</div>",
        "def greet(name):\n    return name",
        "{\n  \"name\": \"made-up\",\n  \"count\": 3\n}",
    ])
    func codeReadsAsCode(_ text: String) {
        #expect(ClipboardCode.looksLikeCode(text))
    }

    @Test(arguments: [
        "Ask the made-up plumber about the estimate\nand whether Tuesday still works",
        "A single line of made-up words.",
        "    An indented line of prose",
        "Dear all,\n\nthe made-up meeting is moved.\n\nThanks",
        "",
        "https://example.com/guides/setup",
    ])
    func proseDoesNot(_ text: String) {
        #expect(!ClipboardCode.looksLikeCode(text))
    }
}
