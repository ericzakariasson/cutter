import Foundation
import Testing

@testable import CutterCore

@Suite struct RecordingDurationTests {
    @Test func aRecordingsLengthReadsAsMinutesAndSeconds() {
        #expect(RecordingDuration.label(seconds: 14) == "0:14")
        #expect(RecordingDuration.label(seconds: 65) == "1:05")
        #expect(RecordingDuration.label(seconds: 60) == "1:00")
        #expect(RecordingDuration.label(seconds: 599) == "9:59")
        #expect(RecordingDuration.label(seconds: 600) == "10:00")
        #expect(RecordingDuration.label(seconds: 0) == "0:00")
    }

    @Test func anHourOrMoreShowsTheHours() {
        #expect(RecordingDuration.label(seconds: 3600) == "1:00:00")
        #expect(RecordingDuration.label(seconds: 3723) == "1:02:03")
        #expect(RecordingDuration.label(seconds: 36_000 + 59) == "10:00:59")
    }

    /// To the nearest second, and a recording that runs at all is never shown as none.
    @Test func partsOfASecondAreRounded() {
        #expect(RecordingDuration.label(seconds: 13.6) == "0:14")
        #expect(RecordingDuration.label(seconds: 14.4) == "0:14")
        #expect(RecordingDuration.label(seconds: 59.5) == "1:00")
        #expect(RecordingDuration.label(seconds: 0.2) == "0:01")
        #expect(RecordingDuration.label(seconds: 0.833) == "0:01")
    }

    @Test func whatIsNotALengthHasNoLabel() {
        #expect(RecordingDuration.label(seconds: -1) == nil)
        #expect(RecordingDuration.label(seconds: .nan) == nil)
        #expect(RecordingDuration.label(seconds: .infinity) == nil)
    }
}

@Suite struct CaptureNameTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2026-12-08 16:58:03 UTC.
    private let date = Date(timeIntervalSince1970: 1_796_749_083)

    @Test func aCaptureIsNamedAsMacOSNamesItsScreenshots() {
        let name = CaptureName.fileName(prefix: nil, date: date, calendar: utc)
        #expect(name == "Screenshot 2026-12-08 at 16.58.03.png")
        // The panel lists it by that name alone, as it lists macOS's own.
        #expect(ScreenshotFinder.kind(fileName: name, isMarkedAsScreenCapture: false, namePrefix: nil) == .screenshot)
    }

    @Test func theNameSetForScreenshotsOnThisMacIsUsed() {
        let name = CaptureName.fileName(prefix: "Capture", date: date, calendar: utc)
        #expect(name == "Capture 2026-12-08 at 16.58.03.png")
        #expect(ScreenshotFinder.kind(fileName: name, isMarkedAsScreenCapture: false, namePrefix: "Capture") == .screenshot)
        #expect(CaptureName.fileName(prefix: "  ", date: date, calendar: utc).hasPrefix("Screenshot 2026"))
        #expect(CaptureName.fileName(prefix: "", date: date, calendar: utc).hasPrefix("Screenshot 2026"))
    }

    @Test func monthsDaysAndTimesKeepTwoDigits() {
        // 2027-01-02 03:04:05 UTC.
        let early = Date(timeIntervalSince1970: 1_798_859_045)
        #expect(CaptureName.fileName(prefix: nil, date: early, calendar: utc) == "Screenshot 2027-01-02 at 03.04.05.png")
    }

    /// Two captures in one second: the second gets a number, and no file is written over.
    @Test func aNameAlreadyInUseIsNotTakenAgain() {
        let first = "Screenshot 2026-12-08 at 16.58.03.png"
        let second = "Screenshot 2026-12-08 at 16.58.03 2.png"
        #expect(CaptureName.fileName(prefix: nil, date: date, calendar: utc) { $0 == first } == second)
        #expect(CaptureName.fileName(prefix: nil, date: date, calendar: utc) { [first, second].contains($0) }
            == "Screenshot 2026-12-08 at 16.58.03 3.png")
    }
}

@Suite struct ScreenRegionActionTests {
    private let newActions: [WindowAction] = [.ocrScreenRegion, .captureAndMarkUp]

    @Test func theTwoActionsComeAfterTheOlderOnesAndKeepTheirKeys() {
        #expect(Array(WindowAction.allCases.suffix(3).prefix(2)) == newActions)
        #expect(WindowAction.ocrScreenRegion.rawValue == "ocrScreenRegion")
        #expect(WindowAction.captureAndMarkUp.rawValue == "captureAndMarkUp")
        #expect(WindowAction.ocrScreenRegion.title == "Copy Text from Screen Region")
        #expect(WindowAction.captureAndMarkUp.title == "Capture and Mark Up")
        #expect(WindowAction.ocrScreenRegion.behavior == .copyTextFromScreenRegion)
        #expect(WindowAction.captureAndMarkUp.behavior == .captureAndMarkUp)
    }

    /// They move no window, so they work without Accessibility access.
    @Test func theyNeedNoAccessibilityAccessAndMoveBetweenNoDisplays() {
        for action in newActions {
            #expect(!action.needsAccessibility)
            #expect(!action.movesBetweenDisplays)
        }
    }

    /// Nothing is taken from anyone's keyboard: the eight defaults are the eight there were.
    @Test func theyHaveNoShortcutUntilOneIsChosen() {
        let configuration = ShortcutConfiguration()
        for action in newActions {
            #expect(configuration.shortcut(for: action) == nil)
            #expect(ShortcutConfiguration.defaultShortcuts[action] == nil)
        }
        #expect(ShortcutConfiguration.defaultShortcuts.count == 8)
        #expect(configuration.assignments.count == 8)
        #expect(configuration.isDefault)
    }

    @Test func aChosenShortcutIsKeptAndLeavesTheDefaultsAlone() throws {
        var configuration = ShortcutConfiguration()
        let text = KeyCombo(keyCode: 17, modifiers: [.control, .command])
        let capture = KeyCombo(keyCode: 46, modifiers: [.control, .command, .shift])
        #expect(configuration.setShortcut(text, for: .ocrScreenRegion) == nil)
        #expect(configuration.setShortcut(capture, for: .captureAndMarkUp) == nil)
        #expect(configuration.action(for: text) == .ocrScreenRegion)
        #expect(configuration.action(for: capture) == .captureAndMarkUp)
        #expect(configuration.assignments.count == 10)

        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: JSONEncoder().encode(configuration))
        #expect(decoded.shortcut(for: .ocrScreenRegion) == text)
        #expect(decoded.shortcut(for: .captureAndMarkUp) == capture)
        for (action, combo) in ShortcutConfiguration.defaultShortcuts {
            #expect(decoded.shortcut(for: action) == combo)
        }
    }

    /// Settings saved before the two actions existed read as they did.
    @Test func settingsSavedBeforeTheyExistedStillLoad() throws {
        let json = #"{"topLeft":{"combo":{"keyCode":1,"modifiers":9}}}"#
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: Data(json.utf8))
        for action in newActions {
            #expect(decoded.shortcut(for: action) == nil)
        }
        #expect(decoded.shortcut(for: .maximize) == ShortcutConfiguration.defaultShortcuts[.maximize])
    }
}
