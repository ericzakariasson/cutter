import AppKit
import Testing

@testable import Cutter
import CutterCore

/// A divider of the test's own. Nothing here is a status item: no test puts anything
/// in the menu bar.
private final class FakeDivider: MenuBarDividerItem {
    let item: MenuBarItem
    private(set) var length: CGFloat = MenuBarCleanupController.expandedLength
    /// Where the menu bar has the divider while it shows; nil until "laid out".
    var shownFrame: CGRect?
    private(set) var isInvisibleAndOff = false
    private(set) var isRemoved = false
    private(set) var history: [String] = []
    /// What taking it out does besides, as macOS forgetting its place.
    var onRemove: (() -> Void)?

    init(item: MenuBarItem, frame: CGRect?) {
        self.item = item
        shownFrame = frame
    }

    /// As the menu bar lays it out: its right end stays, its left end goes out.
    var frame: CGRect? {
        guard let shownFrame else {
            return nil
        }
        return CGRect(x: shownFrame.maxX - length, y: shownFrame.minY, width: length, height: shownFrame.height)
    }

    func showExpanded() {
        length = MenuBarCleanupController.expandedLength
        isInvisibleAndOff = false
        history.append("expanded")
    }

    func showCollapsed(length: CGFloat) {
        self.length = length
        isInvisibleAndOff = true
        history.append("collapsed \(Int(length))")
    }

    func remove() {
        isRemoved = true
        history.append("removed")
        onRemove?()
    }
}

private final class FakeDefaults: MenuBarItemDefaults {
    var numbers: [String: Double] = [:]
    var flags: [String: Bool] = [:]

    func double(forKey key: String) -> Double? { numbers[key] }
    func bool(forKey key: String) -> Bool? { flags[key] }
    func set(_ value: Double, forKey key: String) { numbers[key] = value }
    func remove(forKey key: String) {
        numbers[key] = nil
        flags[key] = nil
    }
}

/// A made-up menu bar: a laptop display with a camera housing and a wide display above
/// it, Cutter's icon 640 pt from the right edge, and the dividers just left of it.
private final class Bar {
    let notched = MenuBarScreen(
        frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
        visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
        safeAreaTop: 32,
        topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
        topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
    )
    let wide = MenuBarScreen(
        frame: CGRect(x: -400, y: 1000, width: 3000, height: 1300),
        visibleFrame: CGRect(x: -400, y: 1000, width: 3000, height: 1270)
    )
    lazy var screens = [notched, wide]
    var icon: CGRect? = CGRect(x: 960, y: 975, width: 22, height: 22)
    var frames: [MenuBarItem: CGRect?] = [
        .hiddenDivider: CGRect(x: 951, y: 975, width: 9, height: 22),
        .alwaysHiddenDivider: CGRect(x: 942, y: 975, width: 9, height: 22),
    ]
    var made: [FakeDivider] = []
    var pointer = CGPoint(x: 800, y: 500)
    var settingsOpen = false
    var ticking: (() -> Void)?
    var tickersStarted = 0
    var tickersStopped = 0
    var later: [(delay: TimeInterval, work: () -> Void)] = []
    var watching: (moves: Bool, scrolls: Bool)?
    var watchesStopped = 0
    var notices: [String?] = []
    var log: [String] = []
    let defaults = FakeDefaults()
    var anchorRemovals = 0
    var anchorInstalls = 0
    var dropdownOpen = false
    /// Where another app's item says it is now, by its id; nil for one that does not say.
    var extraFrames: [String: CGRect] = [:]
    /// Presses asked for, held until the test lets the item's menu "close".
    var presses: [(id: String, answer: (Bool) -> Void)] = []
    var broughtForward: [pid_t] = []

    func divider(_ item: MenuBarItem) -> FakeDivider? {
        made.last { $0.item == item && !$0.isRemoved }
    }

    func controller(_ configuration: MenuBarCleanupConfiguration = MenuBarCleanupConfiguration()) -> MenuBarCleanupController {
        var environment = MenuBarCleanupController.Environment()
        environment.makeDivider = { [unowned self] item in
            let divider = FakeDivider(item: item, frame: frames[item] ?? nil)
            made.append(divider)
            return divider
        }
        environment.anchorFrame = { [unowned self] in icon }
        environment.removeAnchor = { [unowned self] in anchorRemovals += 1 }
        environment.installAnchor = { [unowned self] in anchorInstalls += 1 }
        environment.isDropdownOpen = { [unowned self] in dropdownOpen }
        environment.extraFrame = { [unowned self] in extraFrames[$0.id] }
        environment.press = { [unowned self] extra, answer in presses.append((extra.id, answer)) }
        environment.bringForward = { [unowned self] in broughtForward.append($0) }
        environment.screens = { [unowned self] in screens }
        environment.pointer = { [unowned self] in pointer }
        environment.isSettingsOpen = { [unowned self] in settingsOpen }
        environment.everySecond = { [unowned self] tick in
            tickersStarted += 1
            ticking = tick
            return { [unowned self] in
                tickersStopped += 1
                ticking = nil
            }
        }
        environment.after = { [unowned self] delay, work in later.append((delay, work)) }
        environment.watch = { [unowned self] moves, scrolls, _, _ in
            watching = (moves, scrolls)
            return { [unowned self] in
                watchesStopped += 1
                watching = nil
            }
        }
        environment.defaults = defaults
        environment.notice = { [unowned self] in notices.append($0) }
        environment.log = { [unowned self] in log.append($0) }
        return MenuBarCleanupController(configuration: configuration, environment: environment)
    }

    /// Lets everything that was put off happen, and what that puts off in turn.
    func runLater() {
        var rounds = 0
        while !later.isEmpty, rounds < 100 {
            let work = later
            later = []
            work.forEach { $0.work() }
            rounds += 1
        }
    }

    /// Seconds pass with icons shown.
    func pass(seconds: Int) {
        for _ in 0..<seconds {
            ticking?()
        }
    }
}

private func configuration(_ change: (inout MenuBarCleanupConfiguration) -> Void) -> MenuBarCleanupConfiguration {
    var configuration = MenuBarCleanupConfiguration()
    change(&configuration)
    return configuration
}

@MainActor
@Suite struct MenuBarCleanupLaunchTests {
    @Test func atLaunchTheDividerGoesInAndHidesOnceItIsLaidOut() throws {
        let bar = Bar()
        let controller = bar.controller()

        controller.start()
        // In the menu bar and showing: nothing hides before macOS has placed it.
        let divider = try #require(bar.divider(.hiddenDivider))
        #expect(bar.made.count == 1)
        #expect(controller.state == .expandedAll)
        #expect(divider.history == ["expanded"])

        bar.runLater()
        #expect(controller.state == .collapsed)
        #expect(divider.length == 6000)
        #expect(divider.isInvisibleAndOff)
        // Hidden at launch, nothing counts down to hiding.
        #expect(bar.ticking == nil)
    }

    @Test func theHidingLengthIsTwiceTheWidestDisplay() {
        let bar = Bar()
        let controller = bar.controller()
        #expect(controller.collapsedLength == 6000)
        bar.screens = [bar.notched]
        #expect(controller.collapsedLength == 3200)
    }

    /// The divider has no place on screen for a moment after launch. Nothing is hidden
    /// on a guess: it waits, and hides when the place is known.
    @Test func itWaitsForTheDividerToBeLaidOut() throws {
        let bar = Bar()
        bar.frames[.hiddenDivider] = .some(nil)
        let controller = bar.controller()
        controller.start()
        let divider = try #require(bar.divider(.hiddenDivider))

        // Two looks, and still no place.
        for _ in 0..<2 {
            let work = bar.later
            bar.later = []
            work.forEach { $0.work() }
        }
        #expect(controller.state == .expandedAll)

        divider.shownFrame = CGRect(x: 951, y: 975, width: 9, height: 22)
        bar.runLater()
        #expect(controller.state == .collapsed)
    }

    @Test func aDividerThatIsNeverLaidOutHidesNothing() {
        let bar = Bar()
        bar.frames[.hiddenDivider] = .some(nil)
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        #expect(controller.state == .expandedAll)
        #expect(bar.log.contains("not hiding at launch: macOS has not laid the divider out"))
    }

    @Test func withHidingAtLaunchOffTheIconsStayShown() throws {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        #expect(controller.state == .expandedAll)
        // And they stay: nothing counts down until they have been shown by hand.
        #expect(bar.ticking == nil)
        #expect(try #require(bar.divider(.hiddenDivider)).history == ["expanded"])
    }

    /// With a second divider and hiding at launch off, the always-hidden icons are
    /// hidden all the same: that is what they are for.
    @Test func theAlwaysHiddenIconsAreHiddenAtLaunchEitherWay() throws {
        let bar = Bar()
        let controller = bar.controller(configuration {
            $0.collapseOnLaunch = false
            $0.alwaysHiddenEnabled = true
        })
        controller.start()
        bar.runLater()
        #expect(controller.state == .expanded)
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == 6000)
        #expect(try #require(bar.divider(.hiddenDivider)).length == MenuBarCleanupController.expandedLength)
    }

    @Test func switchedOffNothingGoesIntoTheMenuBar() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.isEnabled = false })
        controller.start()
        bar.runLater()
        #expect(bar.made.isEmpty)
        #expect(controller.state == .off)
        controller.toggle()
        controller.revealAll()
        #expect(!controller.collapse())
        #expect(bar.made.isEmpty)
    }

    /// The icon is made first and the dividers after it, hidden divider before the
    /// always-hidden one: each new item lands left of the last.
    @Test func theDividersAreMadeInOrderFromTheIconOutwards() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        #expect(bar.made.map(\.item) == [.hiddenDivider, .alwaysHiddenDivider])
    }
}

@MainActor
@Suite struct MenuBarCleanupToggleTests {
    private func started(_ bar: Bar, _ configuration: MenuBarCleanupConfiguration = MenuBarCleanupConfiguration()) -> MenuBarCleanupController {
        let controller = bar.controller(configuration)
        controller.start()
        bar.runLater()
        return controller
    }

    @Test func aToggleShowsTheHiddenIconsAndAnotherHidesThem() throws {
        let bar = Bar()
        let controller = started(bar)
        let divider = try #require(bar.divider(.hiddenDivider))
        #expect(controller.state == .collapsed)

        controller.toggle()
        #expect(controller.state == .expandedAll)
        #expect(divider.length == MenuBarCleanupController.expandedLength)
        #expect(!divider.isInvisibleAndOff)

        controller.toggle()
        #expect(controller.state == .collapsed)
        #expect(divider.length == 6000)
        #expect(divider.isInvisibleAndOff)
    }

    /// The state is what the divider's length says, and is kept nowhere else.
    @Test func whetherIconsAreHiddenIsReadOffTheDividersLength() throws {
        let bar = Bar()
        let controller = started(bar)
        let divider = try #require(bar.divider(.hiddenDivider))

        divider.showExpanded()
        #expect(controller.state == .expandedAll)
        divider.showCollapsed(length: 500)
        #expect(controller.state == .collapsed)
    }

    @Test func withASecondDividerAToggleShowsOnlyTheFirstSection() throws {
        let bar = Bar()
        let controller = started(bar, configuration { $0.alwaysHiddenEnabled = true })
        let hidden = try #require(bar.divider(.hiddenDivider))
        let always = try #require(bar.divider(.alwaysHiddenDivider))
        #expect(controller.state == .collapsed)
        #expect(always.length == 6000)

        controller.toggle()
        #expect(controller.state == .expanded)
        #expect(hidden.length == MenuBarCleanupController.expandedLength)
        #expect(always.length == 6000)
        #expect(always.isInvisibleAndOff)

        controller.toggle()
        #expect(controller.state == .collapsed)
    }

    @Test func showingEverythingShowsBothSectionsUntilTheNextHiding() throws {
        let bar = Bar()
        let controller = started(bar, configuration { $0.alwaysHiddenEnabled = true })
        let hidden = try #require(bar.divider(.hiddenDivider))
        let always = try #require(bar.divider(.alwaysHiddenDivider))

        controller.revealAll()
        #expect(controller.state == .expandedAll)
        #expect(hidden.length == MenuBarCleanupController.expandedLength)
        #expect(always.length == MenuBarCleanupController.expandedLength)

        // From the first section showing, too.
        controller.toggle()
        controller.toggle()
        #expect(controller.state == .expanded)
        controller.revealAll()
        #expect(controller.state == .expandedAll)

        controller.toggle()
        #expect(controller.state == .collapsed)
        #expect(always.length == 6000)
        #expect(hidden.length == 6000)
    }

    @Test func withoutASecondDividerShowingEverythingShowsTheHiddenIcons() {
        let bar = Bar()
        let controller = started(bar)
        controller.revealAll()
        #expect(controller.state == .expandedAll)
        #expect(bar.made.count == 1)
    }
}

@MainActor
@Suite struct MenuBarCleanupOrderTests {
    /// A divider dragged to the right of Cutter's icon would push the icon off the
    /// screen with everything else. It is never made long there.
    @Test func aDividerRightOfTheIconNeverHides() throws {
        let bar = Bar()
        bar.frames[.hiddenDivider] = CGRect(x: 990, y: 975, width: 9, height: 22)
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        let divider = try #require(bar.divider(.hiddenDivider))

        #expect(controller.state == .expandedAll)
        #expect(divider.history == ["expanded"])
        #expect(!controller.collapse())
        controller.toggle()
        #expect(divider.length == MenuBarCleanupController.expandedLength)
        // And Settings is given a line that says why, and what to do.
        let notice = try #require(bar.notices.last ?? nil)
        #expect(notice.contains("right of Cutter's icon"))
        #expect(notice.contains("Reset positions"))
    }

    /// Side by side, the two can be a fraction of a point over each other. That is
    /// still left of the icon; half an icon over is not.
    @Test func aFractionOfAPointOverTheIconsEdgeStillCountsAsLeft() throws {
        let bar = Bar()
        bar.frames[.hiddenDivider] = CGRect(x: 951.5, y: 975, width: 9, height: 22)
        let touching = bar.controller()
        touching.start()
        bar.runLater()
        #expect(touching.state == .collapsed)

        let other = Bar()
        other.frames[.hiddenDivider] = CGRect(x: 962, y: 975, width: 9, height: 22)
        let over = other.controller()
        over.start()
        other.runLater()
        #expect(over.state == .expandedAll)
    }

    @Test func draggedBackToTheLeftItHidesAgainAndTheLineGoes() throws {
        let bar = Bar()
        bar.frames[.hiddenDivider] = CGRect(x: 990, y: 975, width: 9, height: 22)
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        let divider = try #require(bar.divider(.hiddenDivider))

        divider.shownFrame = CGRect(x: 951, y: 975, width: 9, height: 22)
        #expect(controller.collapse())
        #expect(controller.state == .collapsed)
        #expect(bar.notices.last == .some(nil))
    }

    @Test func withoutKnowingWhereTheIconIsNothingHides() throws {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        bar.icon = nil
        #expect(!controller.collapse())
        #expect(controller.state == .expandedAll)
    }

    /// The icon and the divider can be reported on different displays. They are
    /// compared by how far each is from the right edge of its own.
    @Test func theOrderHoldsAcrossDisplays() throws {
        let bar = Bar()
        // The divider on the wide display, 649 to 658 pt from its right edge; the icon
        // on the laptop's, 640 pt from its right edge.
        bar.frames[.hiddenDivider] = CGRect(x: 1942, y: 2280, width: 9, height: 22)
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        #expect(controller.state == .collapsed)

        // And one 500 pt from the wide display's edge is right of the icon.
        let other = Bar()
        other.frames[.hiddenDivider] = CGRect(x: 2100, y: 2280, width: 9, height: 22)
        let refusing = other.controller()
        refusing.start()
        other.runLater()
        #expect(refusing.state == .expandedAll)
    }

    /// Should hiding ever take Cutter's own icon out of view, off every display or
    /// under a camera housing, it is undone a moment later and Settings says so.
    @Test(arguments: [
        CGRect(x: -3000, y: 975, width: 22, height: 22), CGRect(x: 800, y: 975, width: 22, height: 22),
        // Right of the housing, which ends at 900, but closer to it than the margin.
        CGRect(x: 907, y: 975, width: 22, height: 22),
    ])
    func hidingIsUndoneIfItTakesCuttersIconOutOfView(_ whereTheIconWent: CGRect) throws {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        let divider = try #require(bar.divider(.hiddenDivider))

        #expect(controller.collapse())
        #expect(controller.state == .collapsed)
        bar.icon = whereTheIconWent
        bar.runLater()

        #expect(controller.state == .expandedAll)
        #expect(divider.length == MenuBarCleanupController.expandedLength)
        let notice = try #require(bar.notices.last ?? nil)
        #expect(notice.contains("was undone"))
        #expect(bar.log.last == "hiding undone: Cutter's icon was no longer in view")
    }

    @Test func withTheIconStillInViewTheHidingStays() {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        #expect(controller.state == .collapsed)
        // Moved a little, as when an icon right of it goes, and still in view.
        bar.icon = CGRect(x: 1000, y: 975, width: 22, height: 22)
        controller.toggle()
        controller.toggle()
        bar.runLater()
        #expect(controller.state == .collapsed)
        #expect(bar.notices.allSatisfy { $0 == nil })
    }

    /// A second divider that is not left of the first hides nothing; the first still
    /// does its work, and Settings says what is wrong.
    @Test func aSecondDividerOutOfOrderStaysShortAndTheFirstStillHides() throws {
        let bar = Bar()
        bar.frames[.alwaysHiddenDivider] = CGRect(x: 971, y: 975, width: 9, height: 22)
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        bar.runLater()

        #expect(try #require(bar.divider(.hiddenDivider)).length == 6000)
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == MenuBarCleanupController.expandedLength)
        #expect(controller.state == .collapsed)
        let notice = try #require(bar.notices.last ?? nil)
        #expect(notice.contains("always-hidden divider"))
    }
}

@MainActor
@Suite struct MenuBarCleanupRehideTests {
    private func shown(_ bar: Bar, _ configuration: MenuBarCleanupConfiguration = MenuBarCleanupConfiguration()) -> MenuBarCleanupController {
        let controller = bar.controller(configuration)
        controller.start()
        bar.runLater()
        controller.toggle()
        return controller
    }

    @Test func shownIconsHideAgainAfterTenSeconds() {
        let bar = Bar()
        let controller = shown(bar)
        #expect(bar.ticking != nil)

        bar.pass(seconds: 9)
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 1)
        #expect(controller.state == .collapsed)
        // Hidden, the counting stops.
        #expect(bar.ticking == nil)
        #expect(bar.tickersStarted == bar.tickersStopped)
    }

    @Test func withTheDelayOffTheyStayAndNothingCounts() {
        let bar = Bar()
        let controller = shown(bar, configuration { $0.autoRehideDelay = .off })
        #expect(bar.ticking == nil)
        #expect(bar.tickersStarted == 0)
        #expect(controller.state == .expandedAll)
    }

    @Test func theCountStandsStillWhileCuttersMenuIsOpen() {
        let bar = Bar()
        let controller = shown(bar)
        bar.pass(seconds: 8)
        controller.isMenuOpen = true
        #expect(controller.isHeld)
        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)

        controller.isMenuOpen = false
        bar.pass(seconds: 1)
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 1)
        #expect(controller.state == .collapsed)
    }

    @Test func theCountStandsStillWhileTheSettingsAreOpen() {
        let bar = Bar()
        let controller = shown(bar)
        bar.settingsOpen = true
        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)
        bar.settingsOpen = false
        bar.pass(seconds: 10)
        #expect(controller.state == .collapsed)
    }

    /// The pointer in the menu bar holds the count, by the height the bar really has
    /// on the display the pointer is on: 33 pt on the laptop's, 30 on the wide one.
    @Test func theCountStandsStillWhileThePointerIsInAMenuBar() {
        let bar = Bar()
        let controller = shown(bar)

        bar.pointer = CGPoint(x: 1200, y: 1000 - 31)
        #expect(controller.isHeld)
        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)

        // 31 pt below the top of the wide display is under its bar.
        bar.pointer = CGPoint(x: 1200, y: 2300 - 31)
        #expect(!controller.isHeld)
        bar.pointer = CGPoint(x: 1200, y: 2300 - 29)
        #expect(controller.isHeld)
        // 23 pt down is inside both; the old fixed 22 pt would have missed it.
        bar.pointer = CGPoint(x: 1200, y: 1000 - 23)
        #expect(controller.isHeld)

        bar.pointer = CGPoint(x: 800, y: 500)
        bar.pass(seconds: 10)
        #expect(controller.state == .collapsed)
    }

    @Test func showingAgainStartsTheCountAfresh() {
        let bar = Bar()
        let controller = shown(bar)
        bar.pass(seconds: 9)
        controller.toggle()
        controller.toggle()
        bar.pass(seconds: 9)
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 1)
        #expect(controller.state == .collapsed)
    }

    @Test func aChangedDelayStartsTheCountAfresh() {
        let bar = Bar()
        let controller = shown(bar)
        bar.pass(seconds: 9)
        controller.apply(configuration { $0.autoRehideDelay = .fiveSeconds })
        bar.pass(seconds: 4)
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 1)
        #expect(controller.state == .collapsed)
    }

    /// When the time is up and the divider has been dragged right of the icon
    /// meanwhile, nothing hides, and it does not try again every second.
    @Test func whenItCannotHideTheCountingStops() throws {
        let bar = Bar()
        let controller = shown(bar)
        try #require(bar.divider(.hiddenDivider)).shownFrame = CGRect(x: 990, y: 975, width: 9, height: 22)
        bar.pass(seconds: 10)
        #expect(controller.state == .expandedAll)
        #expect(bar.ticking == nil)
    }
}

@MainActor
@Suite struct MenuBarCleanupDisplayTests {
    /// A wider display is plugged in while the icons are hidden: the divider grows to
    /// clear it. One is unplugged: it shrinks. Hidden stays hidden throughout.
    @Test func aHidingDividerFollowsTheDisplays() throws {
        let bar = Bar()
        bar.screens = [bar.notched]
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        let divider = try #require(bar.divider(.hiddenDivider))
        #expect(divider.length == 3200)

        bar.screens = [bar.notched, bar.wide]
        controller.screensChanged()
        #expect(divider.length == 6000)
        #expect(controller.state == .collapsed)
        #expect(divider.isInvisibleAndOff)

        bar.screens = [bar.notched]
        controller.screensChanged()
        #expect(divider.length == 3200)
        #expect(controller.state == .collapsed)
    }

    @Test func aShowingDividerIsLeftAlone() throws {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        controller.toggle()
        let divider = try #require(bar.divider(.hiddenDivider))
        let before = divider.history

        bar.screens = [bar.notched]
        controller.screensChanged()
        #expect(divider.history == before)
        #expect(controller.state == .expandedAll)
    }

    @Test func bothDividersFollowWhenBothHide() throws {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        bar.runLater()
        bar.screens = [bar.notched]
        controller.screensChanged()
        #expect(try #require(bar.divider(.hiddenDivider)).length == 3200)
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == 3200)

        // With only the first section showing, the second divider alone follows.
        controller.toggle()
        bar.screens = [bar.notched, bar.wide]
        controller.screensChanged()
        #expect(try #require(bar.divider(.hiddenDivider)).length == MenuBarCleanupController.expandedLength)
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == 6000)
        #expect(controller.state == .expanded)
    }

    @Test func nothingChangedLogsNothing() {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        let lines = bar.log.count
        controller.screensChanged()
        #expect(bar.log.count == lines)
    }
}

@MainActor
@Suite struct MenuBarCleanupQuitAndSettingsTests {
    /// Before quitting, the dividers are made short, so that no icon is left pushed
    /// off the screen. They are not taken out: macOS would forget their places.
    @Test func onQuittingTheDividersAreMadeShortAndStay() throws {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        bar.runLater()
        #expect(controller.state == .collapsed)

        controller.prepareForTermination()

        let hidden = try #require(bar.divider(.hiddenDivider))
        let always = try #require(bar.divider(.alwaysHiddenDivider))
        #expect(hidden.length == MenuBarCleanupController.expandedLength)
        #expect(always.length == MenuBarCleanupController.expandedLength)
        #expect(!hidden.isRemoved)
        #expect(!always.isRemoved)
        #expect(bar.ticking == nil)
    }

    @Test func switchingOffShowsTheIconsThenTakesTheDividersOutKeepingTheirPlaces() throws {
        let bar = Bar()
        bar.defaults.set(641, forKey: MenuBarItem.hiddenDivider.preferredPositionKey)
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        let divider = try #require(bar.divider(.hiddenDivider))
        // Taking a status item out makes macOS forget its place.
        divider.onRemove = { bar.defaults.remove(forKey: MenuBarItem.hiddenDivider.preferredPositionKey) }

        controller.apply(configuration { $0.isEnabled = false })

        #expect(divider.history.suffix(2) == ["expanded", "removed"])
        #expect(controller.state == .off)
        #expect(bar.defaults.position(of: .hiddenDivider) == 641)

        // On again: a new divider, shown, so that it can be seen and icons dragged,
        // and hidden again by the usual count.
        controller.apply(MenuBarCleanupConfiguration())
        #expect(controller.state == .expandedAll)
        #expect(bar.made.count == 2)
        #expect(bar.ticking != nil)
        bar.pass(seconds: 10)
        #expect(controller.state == .collapsed)
    }

    @Test func theSecondDividerComesAndGoesWithItsSetting() throws {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        #expect(controller.state == .collapsed)

        // Added while hiding: behind the first divider already, it hides with it.
        controller.apply(configuration { $0.alwaysHiddenEnabled = true })
        let always = try #require(bar.divider(.alwaysHiddenDivider))
        #expect(always.length == 6000)
        controller.toggle()
        #expect(controller.state == .expanded)

        controller.apply(MenuBarCleanupConfiguration())
        #expect(always.isRemoved)
        #expect(always.history.suffix(2) == ["expanded", "removed"])
        #expect(controller.state == .expandedAll)
    }

    @Test func addedWhileShowingTheSecondDividerShowsToo() throws {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        controller.toggle()
        controller.apply(configuration { $0.alwaysHiddenEnabled = true })
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == MenuBarCleanupController.expandedLength)
        #expect(controller.state == .expandedAll)
    }
}

@MainActor
@Suite struct MenuBarCleanupPositionTests {
    /// With nothing saved, Cutter's items are pinned at the right end of the other
    /// apps' icons: the icon, then the dividers leftwards. The app does this before it
    /// puts its icon in the menu bar, since macOS reads a place when an item goes in.
    @Test func withNothingSavedTheItemsArePinnedBeforeTheIconGoesIn() {
        let defaults = FakeDefaults()
        MenuBarCleanupController.seedPlaces(in: defaults)
        #expect(defaults.position(of: .main) == 0)
        #expect(defaults.position(of: .hiddenDivider) == 1)
        #expect(defaults.position(of: .alwaysHiddenDivider) == 2)

        // With the icon placed, the dividers go in and the icon is left where it is.
        let bar = Bar()
        bar.defaults.numbers = defaults.numbers
        bar.controller(configuration { $0.alwaysHiddenEnabled = true }).start()
        #expect(bar.made.map(\.item) == [.hiddenDivider, .alwaysHiddenDivider])
        #expect(bar.anchorRemovals == 0)
        #expect(bar.anchorInstalls == 0)
    }

    /// Switched on while Cutter runs, its icon is already in the menu bar without a
    /// place. It is taken out, given the pinned place and put in again, and then the
    /// dividers go in.
    @Test func anIconWithoutAPlaceIsPutInAgainAtThePinnedPlace() {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        #expect(bar.anchorRemovals == 1)
        #expect(bar.anchorInstalls == 1)
        #expect(bar.defaults.position(of: .main) == 0)
        #expect(bar.defaults.position(of: .hiddenDivider) == 1)
        #expect(bar.made.count == 1)
    }

    /// Places the user dragged the items to are kept: the icon is not pinned over
    /// them, and a divider without a place goes just left of the icon.
    @Test func placesTheUserChoseAreKept() {
        let bar = Bar()
        bar.defaults.set(640, forKey: MenuBarItem.main.preferredPositionKey)
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        #expect(bar.defaults.position(of: .main) == 640)
        #expect(bar.defaults.position(of: .hiddenDivider) == 641)
        #expect(bar.defaults.position(of: .alwaysHiddenDivider) == 642)
        #expect(bar.anchorRemovals == 0)

        let dragged = Bar()
        dragged.defaults.set(640, forKey: MenuBarItem.main.preferredPositionKey)
        dragged.defaults.set(900, forKey: MenuBarItem.hiddenDivider.preferredPositionKey)
        dragged.controller(configuration { $0.alwaysHiddenEnabled = true }).start()
        #expect(dragged.defaults.position(of: .hiddenDivider) == 900)
        #expect(dragged.defaults.position(of: .alwaysHiddenDivider) == 901)
    }

    /// Resetting forgets every place, the icon's too, and pins the three at the right
    /// end again. Everything shows afterwards.
    @Test func resettingPinsEverythingAtTheRightEndAndShowsEverything() throws {
        let bar = Bar()
        bar.defaults.set(640, forKey: MenuBarItem.main.preferredPositionKey)
        bar.defaults.set(30, forKey: MenuBarItem.hiddenDivider.preferredPositionKey)
        bar.defaults.set(20, forKey: MenuBarItem.alwaysHiddenDivider.preferredPositionKey)
        let controller = bar.controller(configuration { $0.alwaysHiddenEnabled = true })
        controller.start()
        bar.runLater()
        let old = try #require(bar.divider(.hiddenDivider))

        controller.resetDividerPositions()
        bar.runLater()

        // The old dividers were made short before they went.
        #expect(old.history.suffix(2) == ["expanded", "removed"])
        #expect(bar.defaults.position(of: .main) == 0)
        #expect(bar.defaults.position(of: .hiddenDivider) == 1)
        #expect(bar.defaults.position(of: .alwaysHiddenDivider) == 2)
        // The icon was taken out and put in again, to take its new place.
        #expect(bar.anchorRemovals >= 1)
        #expect(bar.anchorInstalls == 1)
        let new = try #require(bar.divider(.hiddenDivider))
        #expect(new !== old)
        #expect(controller.state == .expandedAll)
        #expect(bar.ticking == nil)
        #expect(bar.notices.last == .some(nil))
        #expect(bar.log.contains("places reset"))
    }

    @Test func resettingWhileOffDoesNothing() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.isEnabled = false })
        controller.start()
        controller.resetDividerPositions()
        bar.runLater()
        #expect(bar.made.isEmpty)
        #expect(bar.anchorRemovals == 0)
        #expect(bar.defaults.numbers.isEmpty)
    }

    /// An item saved as "not in the menu bar" would be made without a place, and could
    /// not be brought back. That is dropped before any of Cutter's items is made.
    @Test func aSavedNotVisibleIsDroppedBeforeAnItemIsMade() {
        let defaults = FakeDefaults()
        defaults.flags[MenuBarItem.hiddenDivider.visibleKey] = false
        defaults.flags[MenuBarItem.main.visibleKey] = true
        defaults.numbers[MenuBarItem.hiddenDivider.preferredPositionKey] = 641

        defaults.prepare(.hiddenDivider)
        defaults.prepare(.main)

        #expect(defaults.flags[MenuBarItem.hiddenDivider.visibleKey] == nil)
        #expect(defaults.flags[MenuBarItem.main.visibleKey] == true)
        #expect(defaults.numbers[MenuBarItem.hiddenDivider.preferredPositionKey] == 641)
    }
}

/// The other apps' icons, as made-up items: the tests read no menu bar.
private func extra(_ id: String, x: CGFloat, y: CGFloat = 975, pid: pid_t = 100) -> OtherMenuBarItem {
    OtherMenuBarItem(id: id, pid: pid, title: "Sample \(id)", detail: nil, icon: nil, frame: CGRect(x: x, y: y, width: 24, height: 22))
}

@MainActor
@Suite struct MenuBarCleanupExtrasTests {
    private func started(_ bar: Bar, _ configuration: MenuBarCleanupConfiguration = MenuBarCleanupConfiguration()) -> MenuBarCleanupController {
        let controller = bar.controller(configuration)
        controller.start()
        bar.runLater()
        return controller
    }

    /// While the icons show: what is left of the divider is one of the hidden ones,
    /// what is right of it is not, and what is under the camera housing counts too.
    @Test func whatIsLeftOfTheDividerOrUnderTheHousingIsListed() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        // The divider is at x 951 to 960, the housing ends at 900.
        let all = [extra("right", x: 1100), extra("near", x: 927), extra("far", x: 903), extra("under", x: 870)]

        let hidden = controller.hiddenExtras(in: MenuBarScan(items: all))

        // Nearest the divider first.
        #expect(hidden.map(\.id) == ["near", "far", "under"])
        #expect(hidden.map(\.section) == [.hidden, .hidden, .hidden])
    }

    /// While they are hidden, the divider and everything left of it are far off the
    /// screen; what stays in view is not listed.
    @Test func whileHidingTheItemsPushedOffAreListed() {
        let bar = Bar()
        let controller = started(bar)
        #expect(controller.state == .collapsed)
        // The divider now reaches from x -5040 to 960.
        let all = [extra("shown", x: 1100), extra("first", x: -5064), extra("second", x: -5104)]

        let hidden = controller.hiddenExtras(in: MenuBarScan(items: all))

        #expect(hidden.map(\.id) == ["first", "second"])
    }

    /// An icon right of the divider that is under the camera housing cannot be seen
    /// either, though it is not hidden by Cutter. It is listed, and marked.
    @Test func anIconRightOfTheDividerButUnderTheHousingIsListedToo() {
        let bar = Bar()
        // The divider far to the left, under the housing itself.
        bar.frames[.hiddenDivider] = CGRect(x: 800, y: 975, width: 9, height: 22)
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        let all = [extra("in view", x: 930), extra("clipped", x: 880), extra("left", x: 770)]

        let hidden = controller.hiddenExtras(in: MenuBarScan(items: all))

        #expect(hidden.map(\.id) == ["clipped", "left"])
        #expect(hidden.map(\.section) == [.behindHousing, .hidden])
        // On the wide display, which has no housing, nothing right of the divider is listed.
        #expect(controller.hiddenExtras(in: MenuBarScan(items: [extra("wide", x: 880, y: 2280)])).isEmpty)
    }

    @Test func whatIsLeftOfTheSecondDividerIsMarkedAsAlwaysHidden() {
        let bar = Bar()
        // The second divider further out, with room for an icon between the two.
        bar.frames[.alwaysHiddenDivider] = CGRect(x: 880, y: 975, width: 9, height: 22)
        let controller = bar.controller(configuration {
            $0.collapseOnLaunch = false
            $0.alwaysHiddenEnabled = true
        })
        controller.start()

        let hidden = controller.hiddenExtras(in: MenuBarScan(items: [extra("beyond", x: 850), extra("between", x: 910)]))

        #expect(hidden.map(\.id) == ["between", "beyond"])
        #expect(hidden.map(\.section) == [.hidden, .alwaysHidden])
    }

    /// What Accessibility reports as menu bar items is more than the icons in the menu
    /// bar: some apps also report items with no size, parked at a corner of the
    /// display. Those are no icons, and are never listed, whether the icons are
    /// hidden or shown. They once filled the list.
    @Test func itemsWithoutASizeParkedAtACornerAreNotListed() {
        let placeholders = (0..<12).map { index in
            OtherMenuBarItem(id: "parked-\(index)", pid: 200, title: "Sample system app", detail: nil, icon: nil, frame: CGRect(x: 0, y: 0, width: 0, height: 0))
        }
        let real = [extra("near", x: 927), extra("right", x: 1100)]

        // While the icons show: the divider is at x 951 to 960.
        let shown = Bar()
        let showing = shown.controller(configuration { $0.collapseOnLaunch = false })
        showing.start()
        shown.runLater()
        #expect(showing.hiddenExtras(in: MenuBarScan(items: placeholders + real)).map(\.id) == ["near"])

        // While they are hidden: the divider reaches from far off the screen to 960.
        let bar = Bar()
        let hiding = started(bar)
        #expect(hiding.state == .collapsed)
        #expect(hiding.hiddenExtras(in: MenuBarScan(items: placeholders + [extra("off", x: -5064), extra("right", x: 1100)])).map(\.id) == ["off"])
    }

    /// An item with a size that is not in the menu bar's row is no menu bar icon
    /// either, wherever it stands along the row.
    @Test func anItemOutsideTheMenuBarsRowIsNotListed() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        let elsewhere = [
            extra("below", x: 880, y: 500), extra("bottom", x: 100, y: 0), extra("other display", x: 880, y: 2280),
        ]
        #expect(controller.hiddenExtras(in: MenuBarScan(items: elsewhere)).isEmpty)
    }

    /// macOS reports each item once, for one display's menu bar, and Cutter's own
    /// items with them. The divider that the others are compared with is the one
    /// from that same report. Its window can be reported on another display, where
    /// the same row has other numbers.
    @Test func theDividerFromTheSameReportIsTheOneToCompareWith() {
        let bar = Bar()
        // The window: on the laptop's display, at x 951 to 960.
        let controller = bar.controller(configuration { $0.collapseOnLaunch = false })
        controller.start()
        bar.runLater()
        // The report: everything on the wide display's menu bar, where the divider is
        // at x 1951 to 1960 and the other apps' icons stand around it.
        var scan = MenuBarScan(items: [extra("left", x: 1900, y: 2275), extra("right", x: 2100, y: 2275)])
        scan.own = [.hiddenDivider: CGRect(x: 1951, y: 2275, width: 9, height: 22)]

        let hidden = controller.hiddenExtras(in: scan)

        // By the window's numbers both would be right of the divider, and in another
        // row: nothing would be listed. By the report's, one is left of it.
        #expect(hidden.map(\.id) == ["left"])
        #expect(hidden.map(\.section) == [.hidden])
    }

    @Test func theSecondDividerIsTakenFromTheSameReportToo() {
        let bar = Bar()
        let controller = bar.controller(configuration {
            $0.collapseOnLaunch = false
            $0.alwaysHiddenEnabled = true
        })
        controller.start()
        var scan = MenuBarScan(items: [extra("between", x: 1910, y: 2275), extra("beyond", x: 1850, y: 2275)])
        scan.own = [
            .hiddenDivider: CGRect(x: 1951, y: 2275, width: 9, height: 22),
            .alwaysHiddenDivider: CGRect(x: 1880, y: 2275, width: 9, height: 22),
        ]
        let hidden = controller.hiddenExtras(in: scan)
        #expect(hidden.map(\.id) == ["between", "beyond"])
        #expect(hidden.map(\.section) == [.hidden, .alwaysHidden])
    }

    @Test func withTheCleanupOffNothingIsListed() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.isEnabled = false })
        controller.start()
        #expect(controller.hiddenExtras(in: MenuBarScan(items: [extra("any", x: 100)])).isEmpty)
    }

    // MARK: Opening a hidden item

    /// An item that is pushed off the screen opens its menu off the screen. So the
    /// icons are shown first, the item is waited for until it is back on a display,
    /// and only then pressed.
    @Test func aHiddenItemIsShownWaitedForAndThenPressed() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("timer", x: -5064)
        item.section = .hidden
        bar.extraFrames["timer"] = CGRect(x: -5064, y: 975, width: 24, height: 22)

        controller.open(item)

        // Shown at once; not pressed while the item still says it is off the screen.
        #expect(controller.state == .expandedAll)
        #expect(controller.isPressing)
        for _ in 0..<3 {
            let work = bar.later
            bar.later = []
            work.forEach { $0.work() }
        }
        #expect(bar.presses.isEmpty)

        // macOS has it back in the menu bar: now it is pressed.
        bar.extraFrames["timer"] = CGRect(x: 927, y: 975, width: 24, height: 22)
        bar.runLater()
        #expect(bar.presses.map(\.id) == ["timer"])
        #expect(bar.broughtForward.isEmpty)
    }

    /// The press comes back when the item's menu has closed. Until then the count to
    /// hiding stands still, and afterwards it starts afresh.
    @Test func theCountStandsStillWhileTheItemsMenuIsOpen() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("timer", x: -5064)
        item.section = .hidden
        bar.extraFrames["timer"] = CGRect(x: 927, y: 975, width: 24, height: 22)
        controller.open(item)
        bar.runLater()
        #expect(controller.isHeld)

        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)

        bar.presses[0].answer(true)
        #expect(!controller.isPressing)
        #expect(!controller.isHeld)
        bar.pass(seconds: 9)
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 1)
        #expect(controller.state == .collapsed)
        #expect(bar.log.contains("the item took the press"))
    }

    /// An item that takes no press has its app brought forward instead.
    @Test func anItemThatTakesNoPressHasItsAppBroughtForward() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("stubborn", x: -5064, pid: 4242)
        item.section = .hidden
        bar.extraFrames["stubborn"] = CGRect(x: 927, y: 975, width: 24, height: 22)
        controller.open(item)
        bar.runLater()

        bar.presses[0].answer(false)

        #expect(bar.broughtForward == [4242])
        #expect(!controller.isPressing)
    }

    /// An item that never says it is back is pressed all the same after a while,
    /// and one press at a time.
    @Test func anItemThatNeverComesBackIsPressedAnywayAndOnlyOnce() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("silent", x: -5064)
        item.section = .hidden

        controller.open(item)
        controller.open(item)
        bar.runLater()

        #expect(bar.presses.count == 1)
    }

    @Test func anAlwaysHiddenItemShowsEverythingFirst() throws {
        let bar = Bar()
        let controller = started(bar, configuration { $0.alwaysHiddenEnabled = true })
        var item = extra("backup", x: -9000)
        item.section = .alwaysHidden
        bar.extraFrames["backup"] = CGRect(x: 910, y: 975, width: 24, height: 22)

        controller.open(item)
        bar.runLater()

        #expect(controller.state == .expandedAll)
        #expect(try #require(bar.divider(.alwaysHiddenDivider)).length == MenuBarCleanupController.expandedLength)
        #expect(bar.presses.count == 1)
    }

    /// An item under the camera housing is in the menu bar already: nothing is shown
    /// for it, it is just pressed.
    @Test func anItemUnderTheHousingIsPressedWithoutShowingAnything() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("clipped", x: 880)
        item.section = .behindHousing
        bar.extraFrames["clipped"] = item.frame

        controller.open(item)
        bar.runLater()

        #expect(controller.state == .collapsed)
        #expect(bar.presses.map(\.id) == ["clipped"])
    }

    /// The log says that an item was opened and whether it took the press, and
    /// nothing about which item or whose.
    @Test func theLogNamesNoItem() {
        let bar = Bar()
        let controller = started(bar)
        var item = extra("private", x: -5064, pid: 777)
        item.section = .hidden
        bar.extraFrames["private"] = CGRect(x: 927, y: 975, width: 24, height: 22)
        let before = bar.log.count
        controller.open(item)
        bar.runLater()
        bar.presses[0].answer(false)

        let lines = bar.log.dropFirst(before)
        #expect(lines.contains("opening a hidden item"))
        #expect(lines.contains("the item took no press; its app was brought forward"))
        for line in lines {
            #expect(!line.contains("private"))
            #expect(!line.contains("Sample"))
            #expect(!line.contains("777"))
        }
    }

    // MARK: While the list is open, and after switching on

    @Test func theCountStandsStillWhileTheListIsOpen() {
        let bar = Bar()
        let controller = started(bar)
        controller.toggle()
        bar.dropdownOpen = true
        #expect(controller.isHeld)
        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)
        bar.dropdownOpen = false
        bar.pass(seconds: 10)
        #expect(controller.state == .collapsed)
    }

    /// Switched on in Settings, the divider shows so that icons can be dragged past
    /// it, and the usual count hides them once the settings are closed: it must not
    /// look as if nothing happened.
    @Test func afterSwitchingOnTheIconsHideByTheUsualCount() {
        let bar = Bar()
        let controller = bar.controller(configuration { $0.isEnabled = false })
        controller.start()
        bar.settingsOpen = true

        controller.apply(MenuBarCleanupConfiguration())
        #expect(controller.state == .expandedAll)
        bar.pass(seconds: 60)
        #expect(controller.state == .expandedAll)

        bar.settingsOpen = false
        bar.pass(seconds: 10)
        #expect(controller.state == .collapsed)
    }
}

/// A new status item with no place goes left of all the icons. On a display whose menu
/// bar is full up to the camera housing, that is under the housing.
@MainActor
@Suite struct MenuBarCleanupHousingTests {
    /// A made-up menu bar that is full: the divider ends at x 904, where the
    /// housing ends at 900, and room for another icon between it and Cutter's at 960.
    private func fullBar() -> Bar {
        let bar = Bar()
        bar.icon = CGRect(x: 960, y: 975, width: 36, height: 22)
        bar.frames[.hiddenDivider] = CGRect(x: 880, y: 975, width: 24, height: 22)
        return bar
    }

    @Test func aDividerUnderTheHousingStillHidesAndSettingsSaysWhereItIs() throws {
        let bar = fullBar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()

        // Left of the icon, so it may hide; what is left of it is out of sight.
        #expect(controller.state == .collapsed)
        #expect(bar.notices.last == .some(MenuBarCleanupController.housingNotice))
        #expect(MenuBarCleanupController.housingNotice.contains("camera housing"))
        #expect(bar.log.contains { $0.hasPrefix("at launch:") && $0.contains("divider under a camera housing") })
    }

    @Test func theNoteStaysWhileTheIconsAreShownAndHiddenAgain() {
        let bar = fullBar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        controller.toggle()
        controller.toggle()
        #expect(controller.state == .collapsed)
        #expect(bar.notices.last == .some(MenuBarCleanupController.housingNotice))
    }

    @Test func draggedIntoViewTheNoteGoes() throws {
        let bar = fullBar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        controller.toggle()
        try #require(bar.divider(.hiddenDivider)).shownFrame = CGRect(x: 930, y: 975, width: 24, height: 22)
        controller.toggle()
        #expect(controller.state == .collapsed)
        #expect(bar.notices.last == .some(nil))
    }

    /// On a display without a housing, or right of it, there is nothing to say.
    @Test func aDividerInViewNeedsNoNote() {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()
        #expect(bar.notices.allSatisfy { $0 == nil })
        #expect(!bar.log.contains { $0.contains("camera housing") })

        let onTheWideDisplay = Bar()
        onTheWideDisplay.frames[.hiddenDivider] = CGRect(x: 800, y: 2280, width: 24, height: 22)
        let other = onTheWideDisplay.controller()
        other.start()
        onTheWideDisplay.runLater()
        #expect(other.state == .collapsed)
        #expect(onTheWideDisplay.notices.allSatisfy { $0 == nil })
    }
}

@MainActor
@Suite struct MenuBarCleanupRevealTests {
    private func hiding(_ bar: Bar, _ configuration: MenuBarCleanupConfiguration) -> MenuBarCleanupController {
        let controller = bar.controller(configuration)
        controller.start()
        bar.runLater()
        return controller
    }

    /// Nothing watches the pointer or the scroll wheel unless one of the two is on.
    @Test func nothingIsWatchedUnlessAskedFor() {
        let bar = Bar()
        let controller = hiding(bar, MenuBarCleanupConfiguration())
        #expect(bar.watching == nil)

        controller.apply(configuration { $0.revealOnHover = true })
        #expect(bar.watching?.moves == true)
        #expect(bar.watching?.scrolls == false)

        controller.apply(configuration { $0.revealOnScroll = true })
        #expect(bar.watching?.moves == false)
        #expect(bar.watching?.scrolls == true)

        controller.apply(MenuBarCleanupConfiguration())
        #expect(bar.watching == nil)
        #expect(bar.watchesStopped == 2)
    }

    @Test func switchedOffNothingIsWatched() {
        let bar = Bar()
        let controller = hiding(bar, configuration { $0.revealOnHover = true })
        #expect(bar.watching != nil)
        controller.apply(configuration {
            $0.isEnabled = false
            $0.revealOnHover = true
        })
        #expect(bar.watching == nil)
    }

    @Test func thePointerRestingOverTheIconsShowsThem() {
        let bar = Bar()
        let controller = hiding(bar, configuration { $0.revealOnHover = true })

        bar.pointer = CGPoint(x: 1300, y: 990)
        controller.pointerMoved()
        // Not at once: it has to rest there.
        #expect(controller.state == .collapsed)
        #expect(bar.later.map(\.delay) == [MenuBarCleanupController.hoverDwell])
        // More moves meanwhile do not start more waits.
        controller.pointerMoved()
        #expect(bar.later.count == 1)

        bar.runLater()
        #expect(controller.state == .expandedAll)
    }

    @Test func thePointerPassingThroughShowsNothing() {
        let bar = Bar()
        let controller = hiding(bar, configuration { $0.revealOnHover = true })
        bar.pointer = CGPoint(x: 1300, y: 990)
        controller.pointerMoved()
        bar.pointer = CGPoint(x: 1300, y: 600)
        bar.runLater()
        #expect(controller.state == .collapsed)
    }

    /// Over the menus of the app in front, the left half, resting shows nothing.
    @Test func restingOverTheMenusShowsNothing() {
        let bar = Bar()
        let controller = hiding(bar, configuration { $0.revealOnHover = true })
        bar.pointer = CGPoint(x: 300, y: 990)
        controller.pointerMoved()
        #expect(bar.later.isEmpty)
        #expect(controller.state == .collapsed)
    }

    @Test func scrollingDownOverTheIconsShowsThemAndUpHidesThem() {
        let bar = Bar()
        let controller = hiding(bar, configuration { $0.revealOnScroll = true })
        bar.pointer = CGPoint(x: 2000, y: 2290)

        controller.scrolled(down: false)
        #expect(controller.state == .collapsed)
        controller.scrolled(down: true)
        #expect(controller.state == .expandedAll)
        controller.scrolled(down: true)
        #expect(controller.state == .expandedAll)
        controller.scrolled(down: false)
        #expect(controller.state == .collapsed)

        // Elsewhere on the screen a scroll is none of Cutter's business.
        bar.pointer = CGPoint(x: 2000, y: 2000)
        controller.scrolled(down: true)
        #expect(controller.state == .collapsed)
    }

    @Test func withTheOptionsOffMovesAndScrollsDoNothing() {
        let bar = Bar()
        let controller = hiding(bar, MenuBarCleanupConfiguration())
        bar.pointer = CGPoint(x: 1300, y: 990)
        controller.pointerMoved()
        controller.scrolled(down: true)
        #expect(bar.later.isEmpty)
        #expect(controller.state == .collapsed)
    }

    /// Down is the way the fingers or the wheel went, whichever way macOS scrolls.
    @Test func downIsDownWhicheverWayMacOSScrolls() {
        #expect(MenuBarCleanupController.scrollIsDown(deltaY: 3, isInverted: true) == true)
        #expect(MenuBarCleanupController.scrollIsDown(deltaY: -3, isInverted: true) == false)
        #expect(MenuBarCleanupController.scrollIsDown(deltaY: -3, isInverted: false) == true)
        #expect(MenuBarCleanupController.scrollIsDown(deltaY: 3, isInverted: false) == false)
        #expect(MenuBarCleanupController.scrollIsDown(deltaY: 0, isInverted: true) == nil)
    }
}

@MainActor
@Suite struct MenuBarCleanupLogTests {
    /// The log has numbers about Cutter's own items, and nothing else.
    @Test func theLogHasNumbersAboutCuttersOwnItems() {
        let bar = Bar()
        let controller = bar.controller()
        controller.start()
        bar.runLater()

        #expect(bar.log == [
            "on: 1 divider in the menu bar, 9 pt each while showing",
            "at launch: icon x 960 to 982; divider x 951 to 960; divider left of the icon; hiding length 6000 pt for displays 1600, 3000 pt wide; saved places (icon, divider, second): 0, 1, 2",
            "hiding: divider 6000 pt long",
            "while hiding: icon x 960 to 982; divider x -5040 to 960; divider left of the icon; hiding length 6000 pt for displays 1600, 3000 pt wide; saved places (icon, divider, second): 0, 1, 2",
        ])
    }
}

@MainActor
@Suite struct MenuBarDividerGlyphTests {
    private func bitmap(_ image: NSImage, scale: CGFloat) throws -> NSBitmapImageRep {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * scale), pixelsHigh: Int(image.size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = image.size
        let graphics = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        image.draw(in: NSRect(origin: .zero, size: image.size))
        return bitmap
    }

    @Test func theMarkIsATemplateAsWideAsTheDivider() {
        for item in [MenuBarItem.hiddenDivider, .alwaysHiddenDivider] {
            let image = MenuBarDividerGlyph.image(for: item)
            #expect(image.isTemplate)
            #expect(image.size == CGSize(width: MenuBarCleanupController.expandedLength, height: 14))
        }
        // No wider than it has to be: the menu bar is short of room.
        #expect(MenuBarCleanupController.expandedLength < 12)
    }

    /// A line one point wide, on whole pixels at one and at two pixels to the point,
    /// and quiet: well under full strength.
    @Test(arguments: [1, 2] as [CGFloat])
    func theLineIsThinCrispAndQuiet(_ scale: CGFloat) throws {
        let drawn = try bitmap(MenuBarDividerGlyph.image(for: .hiddenDivider), scale: scale)
        let row = drawn.pixelsHigh / 2
        let strengths = (0..<drawn.pixelsWide).map { drawn.colorAt(x: $0, y: row)?.alphaComponent ?? -1 }
        let lit = strengths.enumerated().filter { $0.element > 0.01 }.map(\.offset)
        #expect(lit == Array(Int(4 * scale)..<Int(5 * scale)))
        for x in lit {
            #expect(abs(strengths[x] - MenuBarDividerGlyph.opacity) < 0.03)
        }
    }

    @Test func theAlwaysHiddenMarkIsTheSameLineInDashes() throws {
        #expect(MenuBarDividerGlyph.segments(for: .hiddenDivider) == [CGRect(x: 4, y: 2, width: 1, height: 10)])
        let dashes = MenuBarDividerGlyph.segments(for: .alwaysHiddenDivider)
        #expect(dashes == [
            CGRect(x: 4, y: 2, width: 1, height: 2), CGRect(x: 4, y: 6, width: 1, height: 2), CGRect(x: 4, y: 10, width: 1, height: 2),
        ])
        let drawn = try bitmap(MenuBarDividerGlyph.image(for: .alwaysHiddenDivider), scale: 2)
        let column = (0..<drawn.pixelsHigh).map { (drawn.colorAt(x: 8, y: $0)?.alphaComponent ?? 0) > 0.2 }
        // Three runs of ink with gaps between.
        let runs = column.reduce(into: (count: 0, last: false)) { state, lit in
            if lit, !state.last {
                state.count += 1
            }
            state.last = lit
        }.count
        #expect(runs == 3)
    }
}
