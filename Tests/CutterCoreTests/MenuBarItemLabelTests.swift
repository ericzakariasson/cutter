import Foundation
import Testing

@testable import CutterCore

private typealias Label = MenuBarItemLabel

/// Every name here is made up.
@Suite struct MenuBarItemLabelTests {
    // MARK: - Tidying

    @Test func nothingIsLeftBeforeOrAfterAText() {
        #expect(Label.tidied(" 1") == "1")
        #expect(Label.tidied("3 ") == "3")
        #expect(Label.tidied("\n\t Sync status \n") == "Sync status")
        // A space that does not break, and marks without width.
        #expect(Label.tidied("\u{00A0}3\u{00A0}") == "3")
        #expect(Label.tidied("\u{FEFF}Sample\u{200B}") == "Sample")
        #expect(Label.tidied("Sample Timer") == "Sample Timer")
    }

    @Test func aTextOfNothingThatShowsIsEmpty() {
        for text in ["", " ", "   ", "\n", "\t\n ", "\u{00A0}", "\u{200B}\u{FEFF}", " \u{2028} "] {
            #expect(Label.tidied(text).isEmpty)
        }
    }

    /// Inside a text, several spaces, a tab or a line end become one space, so that
    /// a row has one line. What holds characters together is left alone.
    @Test func insideATextThereIsOneSpaceAtATime() {
        #expect(Label.tidied("Sync   status") == "Sync status")
        #expect(Label.tidied("Sync\nstatus") == "Sync status")
        #expect(Label.tidied("Sync\t status\r\nnow") == "Sync status now")
        let joined = "A\u{200D}B"
        #expect(Label.tidied(" \(joined) ") == joined)
    }

    // MARK: - What a badge is

    @Test(arguments: ["1", "3", "0", "42", "99+", "999+", "1234", "9999+", "•", "●", "·", "⬤"])
    func aBareCountOrALoneDotIsABadge(_ text: String) {
        #expect(Label.isBadge(text))
    }

    /// Short texts that say something of their own: initials, a percentage, a
    /// temperature, a time, a word, a sentence. And what only looks like a count.
    @Test(arguments: [
        "U.S.", "ABC", "100%", "72°", "12:34", "Sample Server running", "On", "A", "v2", "3 new", "1 2",
        "12345", "+", "++", "1+1", "+1", "1++", "-1", "1.5", "1,234", "#3", "(3)", "②", "••", "• 3", "", " 1",
    ])
    func anythingElseIsNot(_ text: String) {
        #expect(!Label.isBadge(text))
    }

    @Test func aCountAndADotAreToldApart() {
        #expect(Label.isCount("99+"))
        #expect(!Label.isDot("99+"))
        #expect(Label.isDot("●"))
        #expect(!Label.isCount("●"))
        #expect(!Label.isDot("●●"))
    }

    // MARK: - The label

    /// An item that says only how many, with a space before it: the row is called by
    /// the app's name, on one line, and the count, without the space, is its badge.
    @Test func anItemThatOnlyCountsIsCalledByItsAppsName() {
        #expect(Label(title: " 1", description: nil, appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "1"))
        #expect(Label(title: "99+", description: nil, appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "99+"))
        #expect(Label(title: "\n42 ", description: "", appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "42"))
        // The count may be the description as well.
        #expect(Label(title: nil, description: " 3 ", appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "3"))
        #expect(Label(title: "  ", description: "7", appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "7"))
    }

    @Test func aLoneDotIsABadgeToo() {
        #expect(Label(title: " ● ", description: nil, appName: "Sample Radio") == Label(title: "Sample Radio", detail: nil, badge: "●"))
    }

    /// A count beside a description that says what the item is: the row is called
    /// what the item is, with the app's name under it and the count as its badge,
    /// whichever of the two the count was.
    @Test func aCountBesideANameOfItsOwnKeepsBoth() {
        let expected = Label(title: "Inbox", detail: "Sample Chat", badge: "99+")
        #expect(Label(title: "99+", description: "Inbox", appName: "Sample Chat") == expected)
        #expect(Label(title: " Inbox", description: " 99+", appName: "Sample Chat") == expected)
        // A description that only repeats the app's name adds no second line.
        #expect(Label(title: "5", description: "Sample Mail", appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "5"))
        // Of two badges the first is shown.
        #expect(Label(title: "3", description: "•", appName: "Sample Mail") == Label(title: "Sample Mail", detail: nil, badge: "3"))
    }

    /// What says something of its own stays the row's name, with the app's name
    /// under it and no badge.
    @Test(arguments: ["U.S.", "ABC", "100%", "72°", "12:34", "Sample Server running", "Sync status"])
    func aTitleOfItsOwnStaysTheTitle(_ title: String) {
        #expect(Label(title: title, description: nil, appName: "Sample App") == Label(title: title, detail: "Sample App", badge: nil))
        #expect(Label(title: "  \(title)\n", description: nil, appName: " Sample App ") == Label(title: title, detail: "Sample App", badge: nil))
    }

    /// The title comes before the description, as it did.
    @Test func theTitleComesBeforeTheDescription() {
        #expect(Label(title: "Sync status", description: "Shows whether notes are in step", appName: "Sample Notes").title == "Sync status")
        #expect(Label(title: " ", description: "Sync status", appName: "Sample Notes") == Label(title: "Sync status", detail: "Sample Notes", badge: nil))
    }

    /// An item that says nothing, or nothing that shows, or only what its app is
    /// called, is called by its app's name alone.
    @Test func withoutANameOfItsOwnTheRowIsTheAppsName() {
        let expected = Label(title: "Sample App", detail: nil, badge: nil)
        #expect(Label(title: nil, description: nil, appName: "Sample App") == expected)
        #expect(Label(title: "", description: "", appName: "Sample App") == expected)
        #expect(Label(title: "   ", description: "\n", appName: "Sample App") == expected)
        #expect(Label(title: "Sample App", description: nil, appName: "Sample App") == expected)
        #expect(Label(title: " sample app ", description: nil, appName: "Sample App") == expected)
        #expect(Label(title: nil, description: nil, appName: "  Sample App\n") == expected)
    }

    @Test func anAppWithoutANameIsStillARow() {
        #expect(Label(title: nil, description: nil, appName: "") == Label(title: Label.fallbackTitle, detail: nil, badge: nil))
        #expect(Label(title: " 3", description: nil, appName: " ") == Label(title: Label.fallbackTitle, detail: nil, badge: "3"))
        #expect(Label(title: "Sync status", description: nil, appName: "") == Label(title: "Sync status", detail: nil, badge: nil))
        #expect(Label.fallbackTitle == "Menu bar item")
    }

    /// Whatever the item and its app say, nothing in the row begins or ends with a
    /// space or is empty, and a badge is always a badge.
    @Test func nothingInARowIsEverIndentedOrEmpty() {
        let texts: [String?] = [nil, "", " ", " 1", "1 ", "\t99+\n", " • ", " Sync status ", "\nU.S.", "  100%  ", "\u{00A0}7"]
        let apps = ["Sample App", " Sample App ", "", "  "]
        for title in texts {
            for description in texts {
                for app in apps {
                    let label = Label(title: title, description: description, appName: app)
                    for text in [label.title, label.detail, label.badge].compactMap({ $0 }) {
                        #expect(!text.isEmpty)
                        #expect(text == text.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    if let badge = label.badge {
                        #expect(Label.isBadge(badge))
                    }
                    #expect(!Label.isBadge(label.title))
                    #expect(label.detail != label.title)
                }
            }
        }
    }

    // MARK: - Read out

    @Test func theRowIsReadOutWithItsCount() {
        #expect(Label(title: "Sample Mail", detail: nil, badge: "3").spoken == "Sample Mail, 3")
        #expect(Label(title: "Inbox", detail: "Sample Chat", badge: "99+").spoken == "Inbox, Sample Chat, 99+")
        #expect(Label(title: "Sync status", detail: "Sample Notes").spoken == "Sync status, Sample Notes")
        #expect(Label(title: "Sample Timer").spoken == "Sample Timer")
        // A dot says nothing that can be read out.
        #expect(Label(title: "Sample Radio", detail: nil, badge: "●").spoken == "Sample Radio")
    }
}
