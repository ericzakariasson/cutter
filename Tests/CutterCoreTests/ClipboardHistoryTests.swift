import Foundation
import Testing

@testable import CutterCore

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// A made-up text entry copied `second` seconds after the start.
private func text(_ string: String, second: TimeInterval = 0) -> ClipboardEntry {
    ClipboardEntry(
        date: start.addingTimeInterval(second),
        kind: .text,
        items: [[.init(type: ClipboardRules.plainText, data: Data(string.utf8))]]
    )
}

@Suite struct ClipboardHistoryTests {
    @Test func theNewestCopyIsFirst() {
        var history = ClipboardHistory()
        #expect(history.add(text("one", second: 1)) == .added)
        #expect(history.add(text("two", second: 2)) == .added)
        #expect(history.add(text("three", second: 3)) == .added)
        #expect(history.entries.map(\.text) == ["three", "two", "one"])
    }

    /// The same thing copied again is one entry, at the top, with the later time.
    @Test func aRepeatedCopyMovesToTheTop() {
        var history = ClipboardHistory()
        history.add(text("one", second: 1))
        history.add(text("two", second: 2))
        let first = history.entries[1].id

        #expect(history.add(text("one", second: 9)) == .movedToTop)
        #expect(history.entries.map(\.text) == ["one", "two"])
        #expect(history.entries[0].id == first)
        #expect(history.entries[0].date == start.addingTimeInterval(9))
    }

    /// Where a copy came from is not part of what it holds: the same thing copied in
    /// another app is the same entry, which then says where it was copied last.
    @Test func theSourceIsNotPartOfWhatAnEntryHolds() {
        var history = ClipboardHistory()
        var first = text("same", second: 1)
        first.source = "com.example.one"
        var second = text("same", second: 2)
        second.source = "com.example.two"
        history.add(first)
        #expect(history.add(second) == .movedToTop)
        #expect(history.entries.map(\.source) == ["com.example.two"])

        // A copy whose source is not known does not forget the one that was.
        #expect(history.add(text("same", second: 3)) == .movedToTop)
        #expect(history.entries.map(\.source) == ["com.example.two"])
    }

    @Test func theSameTextInAnotherFormIsAnotherEntry() {
        var history = ClipboardHistory()
        history.add(text("one"))
        var rich = text("one")
        rich.items[0].append(.init(type: "public.rtf", data: Data("{\\rtf1 one}".utf8)))
        #expect(history.add(rich) == .added)
        #expect(history.entries.count == 2)
    }

    @Test func theOldestEntriesGoWhenThereAreTooMany() {
        var history = ClipboardHistory(limits: .init(entries: 3))
        for index in 1...5 {
            history.add(text("copy \(index)", second: TimeInterval(index)))
        }
        #expect(history.entries.map(\.text) == ["copy 5", "copy 4", "copy 3"])
    }

    @Test func theOldestEntriesGoWhenTheyTakeTooMuchMemory() {
        var history = ClipboardHistory(limits: .init(entries: 100, bytesPerEntry: 40, bytesInAll: 100))
        for index in 1...5 {
            history.add(text(String(repeating: "\(index)", count: 30), second: TimeInterval(index)))
        }
        #expect(history.entries.count == 3)
        #expect(history.byteCount == 90)
        #expect(history.entries.first?.text?.hasPrefix("5") == true)
    }

    @Test func aCopyOverTheLimitForOneEntryIsNotKept() {
        var history = ClipboardHistory(limits: .init(entries: 10, bytesPerEntry: 8, bytesInAll: 100))
        history.add(text("short"))
        #expect(history.add(text("much too long for this")) == .tooLarge)
        #expect(history.entries.map(\.text) == ["short"])
    }

    /// One entry larger than everything allowed in all is still kept: the newest copy
    /// is never the one to go.
    @Test func theNewestEntryIsNeverTheOneToGo() {
        var history = ClipboardHistory(limits: .init(entries: 10, bytesPerEntry: 50, bytesInAll: 10))
        history.add(text("a first one"))
        history.add(text("a second, longer one"))
        #expect(history.entries.map(\.text) == ["a second, longer one"])
    }

    @Test func anEntryUsedAgainMovesToTheTop() {
        var history = ClipboardHistory()
        history.add(text("one", second: 1))
        history.add(text("two", second: 2))
        history.add(text("three", second: 3))
        let one = history.entries[2].id

        history.moveToTop(id: one, date: start.addingTimeInterval(20))
        #expect(history.entries.map(\.text) == ["one", "three", "two"])
        #expect(history.entries[0].date == start.addingTimeInterval(20))

        history.moveToTop(id: UUID(), date: start)
        #expect(history.entries.count == 3)
    }

    @Test func entriesCanBeRemovedOneByOneOrAllAtOnce() {
        var history = ClipboardHistory()
        history.add(text("one"))
        history.add(text("two"))
        history.remove(id: history.entries[0].id)
        #expect(history.entries.map(\.text) == ["one"])
        history.clear()
        #expect(history.entries.isEmpty)
        #expect(history.byteCount == 0)
    }

    /// Cutter keeps the history in memory only. That it can be encoded is so that a
    /// history kept across restarts stays possible; this round trip is in memory too.
    @Test func theHistoryCanBeEncodedAndReadBack() throws {
        var history = ClipboardHistory(limits: .init(entries: 7))
        history.add(text("one", second: 1))
        history.add(ClipboardEntry(
            date: start.addingTimeInterval(2),
            kind: .image,
            items: [[.init(type: "public.png", data: Data([1, 2, 3]))]]
        ))
        let decoded = try JSONDecoder().decode(ClipboardHistory.self, from: JSONEncoder().encode(history))
        #expect(decoded == history)
    }
}

@Suite struct ClipboardEntryTests {
    @Test func theSizeIsThatOfEverythingKept() {
        var entry = text("12345")
        entry.items[0].append(.init(type: "public.rtf", data: Data(count: 20)))
        entry.items.append([.init(type: ClipboardRules.plainText, data: Data("678".utf8))])
        #expect(entry.byteCount == 28)
        #expect(entry.text == "12345\n678")
    }

    @Test func thePreviewIsOneLine() {
        #expect(text("  first line\n\n\tsecond   line  ").textPreview() == "first line second line")
        #expect(text("").textPreview() == "")
        #expect(text(" \n ").textPreview() == "")
    }

    @Test func aLongTextIsCutOffInThePreview() {
        let preview = text(String(repeating: "word ", count: 200)).textPreview(limit: 24)
        #expect(preview == "word word word word word…")
    }

    @Test func aFilesEntryKnowsItsFiles() {
        let entry = ClipboardEntry(date: start, kind: .files, items: [
            [.init(type: ClipboardRules.fileURL, data: Data("file:///tmp/made-up/A.txt".utf8))],
            [.init(type: ClipboardRules.fileURL, data: Data("file:///tmp/made-up/B%20C.pdf".utf8))],
        ])
        #expect(entry.fileURLs.map(\.path) == ["/tmp/made-up/A.txt", "/tmp/made-up/B C.pdf"])
        #expect(entry.text == nil)
        #expect(entry.image == nil)
    }

    @Test func entriesAreTheSameByWhatTheyHoldNotByWhen() {
        let first = text("same", second: 1)
        let second = text("same", second: 50)
        #expect(first.hasSameContent(as: second))
        #expect(first != second)
        #expect(!first.hasSameContent(as: text("other")))
    }
}

@Suite struct ClipboardRulesTests {
    /// The marks password managers put on what they copy, from nspasteboard.org.
    @Test func markedCopiesAreRecognised() {
        #expect(ClipboardRules.mark(in: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]) == .concealed)
        #expect(ClipboardRules.mark(in: ["org.nspasteboard.TransientType", "public.utf8-plain-text"]) == .transient)
        #expect(ClipboardRules.mark(in: ["org.nspasteboard.AutoGeneratedType"]) == .autoGenerated)
        #expect(ClipboardRules.mark(in: ["public.utf8-plain-text", "public.rtf"]) == nil)
        #expect(ClipboardRules.mark(in: []) == nil)
    }

    @Test func theOlderMarksCountToo() {
        #expect(ClipboardRules.mark(in: ["com.agilebits.onepassword"]) == .concealed)
        #expect(ClipboardRules.mark(in: ["de.petermaurer.TransientPasteboardType"]) == .transient)
        #expect(ClipboardRules.mark(in: ["com.typeit4me.clipping"]) == .autoGenerated)
        #expect(ClipboardRules.mark(in: ["Pasteboard generator type"]) == .autoGenerated)
    }

    @Test func aSecretIsASecretWhateverElseItIsMarkedAs() {
        #expect(ClipboardRules.mark(in: ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"]) == .concealed)
    }

    @Test func aLinksAddressAndNameAreKeptWithItsText() throws {
        let plan = try #require(ClipboardRules.plan(for: [["public.url-name", "public.utf8-plain-text", "public.url"]]))
        #expect(plan.kind == .text)
        #expect(plan.types == [["public.utf8-plain-text", "public.url", "public.url-name"]])
    }

    @Test func textIsKeptWithItsFormattingAndNothingPrivate() throws {
        let plan = try #require(ClipboardRules.plan(for: [
            ["com.example.private", "public.html", "public.utf8-plain-text", "public.rtf", "public.utf16-plain-text"],
        ]))
        #expect(plan.kind == .text)
        #expect(plan.types == [["public.utf8-plain-text", "public.rtf", "public.html"]])
    }

    /// A copied file also offers its name as text; it is a file all the same.
    @Test func filesComeBeforeText() throws {
        let plan = try #require(ClipboardRules.plan(for: [
            ["public.file-url", "public.utf8-plain-text"],
            ["public.utf8-plain-text"],
            ["public.file-url"],
        ]))
        #expect(plan.kind == .files)
        #expect(plan.types == [["public.file-url"], [], ["public.file-url"]])
    }

    /// Copied text sometimes comes with a picture of itself; it is text all the same.
    @Test func textComesBeforePictures() throws {
        let plan = try #require(ClipboardRules.plan(for: [["public.tiff", "public.utf8-plain-text"]]))
        #expect(plan.kind == .text)
        #expect(plan.types == [["public.utf8-plain-text"]])
    }

    @Test func ofAPicturesFormatsOneIsKept() throws {
        let both = try #require(ClipboardRules.plan(for: [["public.tiff", "public.png", "public.html"]]))
        #expect(both.kind == .image)
        #expect(both.types == [["public.png"]])
        let tiffOnly = try #require(ClipboardRules.plan(for: [["public.tiff"]]))
        #expect(tiffOnly.types == [["public.tiff"]])
    }

    @Test func whatIsNeitherTextNorAPictureNorAFileIsNotKept() {
        #expect(ClipboardRules.plan(for: [["com.example.private", "public.rtf"]]) == nil)
        #expect(ClipboardRules.plan(for: []) == nil)
        #expect(ClipboardRules.plan(for: [[]]) == nil)
    }
}

/// A row's title and kind, made from the entry alone. All addresses here are made up.
@Suite struct ClipboardSummaryTests {
    private func summary(_ string: String, extra: [(String, String)] = []) -> ClipboardSummary {
        var entry = text(string)
        entry.items[0].append(contentsOf: extra.map { .init(type: $0.0, data: Data($0.1.utf8)) })
        return ClipboardSummary(entry)
    }

    /// The site first, then the part that tells one link on it from another.
    @Test func aLinkIsItsSiteAndWhatTellsItApart() {
        let link = summary("https://www.example.com/guides/getting-started/")
        #expect(link.flavor == .link)
        #expect(link.title == "example.com › guides/getting-started")
        #expect(link.kind == "Link")

        #expect(summary("  http://example.org  \n").title == "example.org")
        #expect(summary("https://EXAMPLE.org/").title == "example.org")
        #expect(summary("https://example.com/caf%C3%A9/menu").title == "example.com › café/menu")
    }

    private func told(_ strings: [String], names: [String?] = []) -> [ClipboardSummary] {
        ClipboardSummary.tellingApart(strings.enumerated().map { index, string in
            var entry = text(string)
            if names.indices.contains(index), let name = names[index] {
                entry.items[0].append(.init(type: "public.url-name", data: Data(name.utf8)))
            }
            return entry
        })
    }

    /// Two links that differ only in what is asked for behind a longer path would have
    /// the same title. In a list, each of them then shows the whole of what follows the
    /// site. A link that already differs stays as short as it was.
    @Test func twoLinksThatWouldReadTheSameSayMoreOfTheirAddresses() {
        let rows = told([
            "https://example.com/a/b/c?id=1",
            "https://example.com/a/b/c?id=2",
            "https://example.com/a/b/d?id=3",
            "https://example.com/a/b/c#part",
        ])
        #expect(rows.map(\.title) == [
            "example.com › a/b/c?id=1",
            "example.com › a/b/c?id=2",
            "example.com › a/b/d",
            "example.com › a/b/c#part",
        ])
        #expect(rows.allSatisfy { $0.kind == "Link" })
        #expect(Set(rows).count == 4)
    }

    /// Links that differ before the site, or only in how the site is written, are told
    /// apart by the address as it was copied.
    @Test func linksThatDifferOnlyBeforeThePathShowTheAddressAsCopied() {
        let rows = told(["http://example.com/a", "https://example.com/a", "https://www.example.com/a", "https://example.com/b"])
        #expect(rows.map(\.title) == [
            "http://example.com/a", "https://example.com/a", "https://www.example.com/a", "example.com › b",
        ])
    }

    /// Links named alike keep their names and are told apart in the line below.
    @Test func linksWithTheSameNameAreToldApartBelowIt() {
        let rows = told(
            ["https://example.com/a/b", "https://example.com/a/c", "https://example.org/a/b"],
            names: ["Read more", "Read more", "Read more"]
        )
        #expect(rows.map(\.title) == ["Read more", "Read more", "Read more"])
        #expect(rows.map(\.kind) == ["Link · example.com › a/b", "Link · example.com › a/c", "Link · example.org"])
    }

    /// Only links have more to say. Two texts that begin alike stay as they are, and a
    /// list without two rows alike is the entries on their own.
    @Test func whatHasNoMoreToSayStaysAsItIs() {
        let rows = told(["made-up\none", "made-up\ntwo", "https://example.com/a/b/c?id=1"])
        #expect(rows.map(\.title) == ["made-up", "made-up", "example.com › a/b/c"])
        #expect(told([]).isEmpty)
        #expect(told(["https://example.com/a/b/c?id=1"]) == [summary("https://example.com/a/b/c?id=1")])
    }

    /// A very long address keeps both its ends, where a row cuts in the middle anyway.
    @Test func aVeryLongAddressKeepsBothEnds() {
        let long = summary("https://example.com/" + String(repeating: "a", count: 900) + "/the-end")
        #expect(long.title.count == 601)
        #expect(long.title.hasPrefix("example.com › aaa"))
        #expect(long.title.hasSuffix("aaa/the-end"))
        #expect(long.title.contains("…"))
        // Up to that length it is whole.
        let whole = summary("https://example.com/" + String(repeating: "a", count: 300) + "/the-end")
        #expect(!whole.title.contains("…"))
    }

    /// With a short path, what is asked for is shown from the start. Behind a longer one
    /// it is left out, until two links need it to be told apart.
    @Test func theQueryCountsOnlyWhenThePathIsShort() {
        #expect(summary("https://example.com/watch?v=made-up-id").title == "example.com › watch?v=made-up-id")
        #expect(summary("https://example.com/?page=2").title == "example.com › ?page=2")
        #expect(summary("https://example.com/a/b/c?ref=newsletter&id=1").title == "example.com › a/b/c")
        #expect(summary("https://example.com/#pricing").title == "example.com › #pricing")
    }

    /// A copy can carry the link's own name, the words that were linked. Then that is
    /// the title, and the site moves to the line below.
    @Test func aLinkThatCarriesItsNameIsCalledThat() {
        let named = summary("https://example.com/articles/42", extra: [("public.url-name", "  A made-up\narticle ")])
        #expect(named.flavor == .link)
        #expect(named.title == "A made-up article")
        #expect(named.kind == "Link · example.com")

        // A name that is only the address again adds nothing.
        let same = summary("https://example.com/a", extra: [("public.url-name", "https://example.com/a")])
        #expect(same.title == "example.com › a")
        #expect(same.kind == "Link")
    }

    /// Some apps put the link's words on the clipboard as the text and the address beside it.
    @Test func textCopiedWithAnAddressIsANamedLink() {
        let link = summary("A made-up page", extra: [("public.url", "https://docs.example.com/page")])
        #expect(link.flavor == .link)
        #expect(link.title == "A made-up page")
        #expect(link.kind == "Link · docs.example.com")
    }

    @Test func whatIsNotOneWebAddressIsNotALink() {
        for string in ["see https://example.com", "https://example.com and more", "example.com", "mailto:someone@example.com", "file:///tmp/a", "https://"] {
            #expect(summary(string).flavor != .link, "\(string)")
        }
    }

    @Test func aColourWrittenOutIsAColour() {
        let orange = summary(" #ff9f0a ")
        #expect(orange.flavor == .color(ClipboardColor(red: 1, green: 159.0 / 255, blue: 10.0 / 255)))
        #expect(orange.title == "#FF9F0A")
        #expect(orange.kind == "Color")

        #expect(ClipboardColor(text: "#fff") == ClipboardColor(red: 1, green: 1, blue: 1))
        #expect(ClipboardColor(text: "#00000080")?.alpha == 128.0 / 255)
        #expect(ClipboardColor(text: "rgb(255, 0, 0)") == ClipboardColor(red: 1, green: 0, blue: 0))
        #expect(ClipboardColor(text: "RGBA(0, 0, 255, 0.5)") == ClipboardColor(red: 0, green: 0, blue: 1, alpha: 0.5))
        #expect(summary("rgb(255, 0, 0)").title == "rgb(255, 0, 0)")
    }

    @Test func whatOnlyLooksLikeAColourIsText() {
        for string in ["#12345", "#ggg", "#issue", "rgb(300, 0, 0)", "rgb(1, 2)", "rgba(1, 2, 3, 4)", "the colour #fff", "#"] {
            #expect(ClipboardColor(text: string) == nil, "\(string)")
            #expect(summary(string).flavor == .text, "\(string)")
        }
    }

    /// The first line that says something: not a blank one, a lone bracket or a rule.
    @Test func textIsCalledByItsFirstMeaningfulLine() {
        let code = summary("\n{\n    // made-up\n    return 1\n}\n")
        #expect(code.flavor == .text)
        #expect(code.title == "// made-up")
        #expect(code.kind == "Text, 4 lines")

        #expect(summary("---\n\nA made-up   heading\nbody").title == "A made-up heading")
        #expect(summary("one line").kind == "Text")
        #expect(summary("one line").title == "one line")
    }

    @Test func textWithNothingToSayIsStillCalledSomething() {
        #expect(summary("{ }\n---").title == "{ } ---")
        #expect(summary("  \n ").title == "Blank text")
        let long = summary(String(repeating: "word ", count: 100)).title
        #expect(long.hasSuffix("word…"))
        #expect(long.count <= 201)
    }

    @Test func aPictureIsAPicture() {
        let entry = ClipboardEntry(date: start, kind: .image, items: [[.init(type: "public.png", data: Data([1]))]])
        #expect(ClipboardSummary(entry) == ClipboardSummary(flavor: .picture, title: "Picture", kind: "Picture"))
    }

    @Test func filesAreCalledByTheirNamesAndSayWhereTheyAre() {
        func files(_ paths: [String], home: String? = "/Users/sample") -> ClipboardSummary {
            ClipboardSummary(ClipboardEntry(date: start, kind: .files, items: paths.map {
                [.init(type: ClipboardRules.fileURL, data: Data("file://\($0)".utf8))]
            }), home: home)
        }
        let one = files(["/Users/sample/Desktop/One.txt"])
        #expect(one.flavor == .files)
        #expect(one.title == "One.txt")
        #expect(one.kind == "File in ~/Desktop")

        let three = files(["/Users/sample/Docs/A.txt", "/Users/sample/Docs/B.txt", "/Users/sample/Docs/C.txt"])
        #expect(three.title == "A.txt, B.txt, C.txt")
        #expect(three.kind == "3 files in ~/Docs")

        #expect(files(["/Users/sample/A.txt", "/Volumes/Sample/B.txt"]).kind == "2 files")
        #expect(files(["/Users/sample/A.txt"]).kind == "File in ~")
        #expect(files(["/Volumes/Sample/Docs/A.txt"], home: nil).kind == "File in /Volumes/Sample/Docs")
        // Another folder whose name merely begins like the home folder's is not shortened.
        #expect(files(["/Users/sample-other/A.txt"]).kind == "File in /Users/sample-other")
    }
}
