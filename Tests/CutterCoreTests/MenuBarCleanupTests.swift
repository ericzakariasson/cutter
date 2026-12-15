import Foundation
import Testing

@testable import CutterCore

private typealias Geometry = MenuBarCleanupGeometry

/// A laptop display with a camera housing, and a wide display without one. Made-up
/// numbers in the proportions of real ones.
private let notched = MenuBarScreen(
    frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
    visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
    safeAreaTop: 32,
    topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
    topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
)
private let wide = MenuBarScreen(
    frame: CGRect(x: -400, y: 1000, width: 3000, height: 1300),
    visibleFrame: CGRect(x: -400, y: 1000, width: 3000, height: 1270)
)

@Suite struct MenuBarCleanupConfigurationTests {
    @Test func theDefaultsAreOnWithTenSecondsAndNothingExtra() {
        let configuration = MenuBarCleanupConfiguration()
        #expect(configuration.isEnabled)
        #expect(configuration.autoRehideDelay == .tenSeconds)
        #expect(!configuration.alwaysHiddenEnabled)
        #expect(!configuration.revealOnHover)
        #expect(!configuration.revealOnScroll)
        #expect(configuration.collapseOnLaunch)
    }

    @Test func theDelaysAreOffFiveTenFifteenAndThirtySeconds() {
        let delays = MenuBarCleanupConfiguration.AutoRehideDelay.allCases
        #expect(delays == [.off, .fiveSeconds, .tenSeconds, .fifteenSeconds, .thirtySeconds])
        #expect(delays.map(\.seconds) == [nil, 5, 10, 15, 30])
        #expect(delays.map(\.title) == ["Off", "5 seconds", "10 seconds", "15 seconds", "30 seconds"])
    }

    @Test func itIsSavedAndLoadedWhole() {
        let store = MenuBarCleanupStore(storage: InMemoryShortcutStorage())
        #expect(store.load() == MenuBarCleanupConfiguration())

        var configuration = MenuBarCleanupConfiguration()
        configuration.isEnabled = false
        configuration.autoRehideDelay = .thirtySeconds
        configuration.alwaysHiddenEnabled = true
        configuration.revealOnHover = true
        configuration.revealOnScroll = true
        configuration.collapseOnLaunch = false
        store.save(configuration)
        #expect(store.load() == configuration)
    }

    @Test func itIsKeptUnderAKeyOfItsOwnBesideTheShortcuts() {
        let storage = InMemoryShortcutStorage()
        var configuration = MenuBarCleanupConfiguration()
        configuration.autoRehideDelay = .off
        MenuBarCleanupStore(storage: storage).save(configuration)

        #expect(storage.data(forKey: "menuBarCleanup") != nil)
        #expect(storage.data(forKey: "shortcuts") == nil)
        #expect(ShortcutStore(storage: storage).load().isDefault)
    }

    /// Settings saved by an earlier version, with fewer of them, or with a value this
    /// version does not know: what can be read is kept, the rest is the default.
    @Test func whatIsMissingOrUnreadableKeepsItsDefault() throws {
        let partial = try JSONDecoder().decode(MenuBarCleanupConfiguration.self, from: Data(#"{"isEnabled":false}"#.utf8))
        #expect(!partial.isEnabled)
        #expect(partial.autoRehideDelay == .tenSeconds)
        #expect(partial.collapseOnLaunch)

        let odd = try JSONDecoder().decode(MenuBarCleanupConfiguration.self, from: Data(#"{"autoRehideDelay":7,"revealOnHover":true}"#.utf8))
        #expect(odd.autoRehideDelay == .tenSeconds)
        #expect(odd.revealOnHover)
        #expect(odd.isEnabled)

        let storage = InMemoryShortcutStorage()
        storage.setData(Data("not json".utf8), forKey: "menuBarCleanup")
        #expect(MenuBarCleanupStore(storage: storage).load() == MenuBarCleanupConfiguration())
    }
}

@Suite struct MenuBarCollapsedLengthTests {
    /// Twice the widest display, so that the icons leave the widest one too.
    @Test func itIsTwiceTheWidestDisplay() {
        #expect(Geometry.collapsedLength(screenWidths: [1600, 3000]) == 6000)
        #expect(Geometry.collapsedLength(screenWidths: [3000, 1600]) == 6000)
        #expect(Geometry.collapsedLength(screenWidths: [1600]) == 3200)
        #expect(Geometry.collapsedLength(screenWidths: [1440, 1920, 2560]) == 5120)
    }

    /// Sized from the display in use, a divider fit for the laptop's display would
    /// leave hidden icons showing on the wide one beside it.
    @Test func theNarrowDisplaysLengthWouldNotClearTheWideOne() {
        let fromTheNarrowOne = Geometry.collapsedLength(screenWidths: [notched.frame.width])
        let fromBoth = Geometry.collapsedLength(screenWidths: [notched.frame.width, wide.frame.width])
        #expect(fromTheNarrowOne == 3200)
        #expect(fromBoth > fromTheNarrowOne)
        #expect(fromBoth >= 2 * wide.frame.width)
    }

    @Test func itIsNeverUnderFiveHundredOrOverTenThousand() {
        #expect(Geometry.collapsedLength(screenWidths: []) == 500)
        #expect(Geometry.collapsedLength(screenWidths: [0]) == 500)
        #expect(Geometry.collapsedLength(screenWidths: [200]) == 500)
        #expect(Geometry.collapsedLength(screenWidths: [250]) == 500)
        #expect(Geometry.collapsedLength(screenWidths: [251]) == 502)
        #expect(Geometry.collapsedLength(screenWidths: [5000]) == 10_000)
        #expect(Geometry.collapsedLength(screenWidths: [5120]) == 10_000)
        #expect(Geometry.collapsedLength(screenWidths: [7680, 1600]) == 10_000)
        #expect(Geometry.collapsedLength(screenWidths: [.infinity, 1600]) == 3200)
        #expect(Geometry.collapsedLength(screenWidths: [.nan]) == 500)
    }

    /// For ordinary displays the length is worked out, never the fixed ten thousand
    /// that has made menu bars use memory without end.
    @Test func ordinaryDisplaysNeverGetTheFixedMaximum() {
        for width in stride(from: CGFloat(1024), through: 4096, by: 128) {
            #expect(Geometry.collapsedLength(screenWidths: [width]) == width * 2)
            #expect(Geometry.collapsedLength(screenWidths: [width]) < Geometry.maximumCollapsedLength)
        }
    }

    @Test func aDividerIsHidingWhenItIsLongerThanWhenItShows() {
        #expect(!Geometry.isCollapsed(length: 9, expandedLength: 9))
        #expect(!Geometry.isCollapsed(length: 0, expandedLength: 9))
        #expect(Geometry.isCollapsed(length: 6000, expandedLength: 9))
        #expect(Geometry.isCollapsed(length: 500, expandedLength: 9))
        #expect(Geometry.isCollapsed(length: 9.5, expandedLength: 9))
    }
}

@Suite struct MenuBarDividerOrderTests {
    @Test func aDividerMayHideOnlyLeftOfTheIcon() {
        #expect(Geometry.dividerIsLeftOfAnchor(dividerMaxX: 940, anchorMinX: 960))
        // Touching: the divider ends where the icon begins.
        #expect(Geometry.dividerIsLeftOfAnchor(dividerMaxX: 960, anchorMinX: 960))
        #expect(!Geometry.dividerIsLeftOfAnchor(dividerMaxX: 960.5, anchorMinX: 960))
        // Dragged to the right of the icon: hiding would take the icon with it.
        #expect(!Geometry.dividerIsLeftOfAnchor(dividerMaxX: 1000, anchorMinX: 960))
    }

    /// The two may be reported on different displays. Each is then measured from the
    /// right edge of its own display, which is where the icons begin on both.
    @Test func itemsOnDifferentDisplaysAreComparedFromTheRightEdge() {
        // The icon 640 pt from the right edge of the laptop's display.
        let icon = CGRect(x: 960, y: 975, width: 22, height: 22)
        // A divider 649 to 658 pt from the right edge of the wide display: left of it.
        let left = CGRect(x: 2600 - 658, y: 2280, width: 9, height: 22)
        // And one 500 pt from that edge: right of it, though its x is larger either way.
        let right = CGRect(x: 2600 - 500, y: 2280, width: 9, height: 22)

        #expect(Geometry.dividerIsLeftOfAnchor(divider: left, onScreen: wide.frame, anchor: icon, onScreen: notched.frame))
        #expect(!Geometry.dividerIsLeftOfAnchor(divider: right, onScreen: wide.frame, anchor: icon, onScreen: notched.frame))
        // Compared by their x alone, both would have been called right of the icon.
        #expect(!Geometry.dividerIsLeftOfAnchor(dividerMaxX: left.maxX, anchorMinX: icon.minX))
    }

    @Test func withoutADisplayToMeasureFromTheXsAreCompared() {
        let icon = CGRect(x: 960, y: 975, width: 22, height: 22)
        let divider = CGRect(x: 951, y: 975, width: 9, height: 22)
        #expect(Geometry.dividerIsLeftOfAnchor(divider: divider, onScreen: nil, anchor: icon, onScreen: notched.frame))
        #expect(!Geometry.dividerIsLeftOfAnchor(divider: icon, onScreen: nil, anchor: divider, onScreen: nil))
    }

    @Test func anItemIsOnTheDisplayThatHoldsItsMiddle() {
        let screens = [notched.frame, wide.frame]
        #expect(Geometry.screen(holding: CGRect(x: 960, y: 975, width: 22, height: 22), among: screens) == notched.frame)
        #expect(Geometry.screen(holding: CGRect(x: 2000, y: 2280, width: 9, height: 22), among: screens) == wide.frame)
        // A divider that is hiding reaches far off every display.
        #expect(Geometry.screen(holding: CGRect(x: -5040, y: 975, width: 6000, height: 22), among: screens) == nil)
    }
}

@Suite struct MenuBarHeightTests {
    /// What the display's usable area leaves free at the top, which differs from
    /// display to display.
    @Test func itIsWhatTheUsableAreaLeavesFreeAtTheTop() {
        #expect(notched.menuBarHeight == 33)
        #expect(wide.menuBarHeight == 30)
        #expect(Geometry.menuBarHeight(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805), safeAreaTop: 0
        ) == 25)
    }

    /// With the menu bar set to hide, a display with a camera housing still has the
    /// housing's height; one without has none.
    @Test func aHiddenMenuBarLeavesTheHousingsHeightOrNothing() {
        #expect(Geometry.menuBarHeight(frame: notched.frame, visibleFrame: notched.frame, safeAreaTop: 32) == 32)
        #expect(Geometry.menuBarHeight(frame: wide.frame, visibleFrame: wide.frame, safeAreaTop: 0) == 0)
        // Never negative, whatever the frames say.
        #expect(Geometry.menuBarHeight(
            frame: CGRect(x: 0, y: 0, width: 100, height: 100), visibleFrame: CGRect(x: 0, y: 0, width: 100, height: 120), safeAreaTop: 0
        ) == 0)
    }

    @Test func theMenuBarIsTheStripAtTheTopOfItsDisplay() {
        #expect(Geometry.menuBarRect(frame: notched.frame, height: 33) == CGRect(x: 0, y: 967, width: 1600, height: 33))
        #expect(Geometry.menuBarRect(frame: wide.frame, height: 30) == CGRect(x: -400, y: 2270, width: 3000, height: 30))
    }

    @Test func aPointIsInTheMenuBarByTheDisplaysOwnHeight() {
        // 31 pt below the top: inside the laptop's 33 pt bar, outside the wide one's 30.
        #expect(notched.hasInMenuBar(CGPoint(x: 900, y: 1000 - 31)))
        #expect(!wide.hasInMenuBar(CGPoint(x: 900, y: 2300 - 31)))
        #expect(wide.hasInMenuBar(CGPoint(x: 900, y: 2300 - 29)))
        // The very top counts: the pointer pushed against the edge of the screen.
        #expect(notched.hasInMenuBar(CGPoint(x: 0, y: 1000)))
        #expect(!notched.hasInMenuBar(CGPoint(x: 900, y: 966)))
        // On the other display, or beside this one: not in this one's bar.
        #expect(!notched.hasInMenuBar(CGPoint(x: 900, y: 2290)))
        #expect(!notched.hasInMenuBar(CGPoint(x: 1601, y: 990)))
        // A display whose bar is hidden has no strip to be in.
        #expect(!Geometry.isPoint(CGPoint(x: 10, y: 100), inMenuBarOf: CGRect(x: 0, y: 0, width: 100, height: 100), height: 0))
    }

    /// Resting and scrolling count on the half where the icons are; the other half has
    /// the menus of the app in front.
    @Test func theIconsHalfIsTheRightHalf() {
        #expect(notched.hasInIconHalfOfMenuBar(CGPoint(x: 1500, y: 990)))
        #expect(notched.hasInIconHalfOfMenuBar(CGPoint(x: 800, y: 990)))
        #expect(!notched.hasInIconHalfOfMenuBar(CGPoint(x: 400, y: 990)))
        #expect(!notched.hasInIconHalfOfMenuBar(CGPoint(x: 1500, y: 900)))
        #expect(wide.hasInIconHalfOfMenuBar(CGPoint(x: 2000, y: 2290)))
        #expect(!wide.hasInIconHalfOfMenuBar(CGPoint(x: 0, y: 2290)))
    }
}

@Suite struct MenuBarNotchTests {
    @Test func theHousingLiesBetweenTheTwoFreeAreas() {
        #expect(notched.notch == 700...900)
        #expect(notched.roomRightOfNotch == 700)
        #expect(wide.notch == nil)
        #expect(wide.roomRightOfNotch == nil)
    }

    @Test func emptyOrMissingAreasMeanNoHousing() {
        let area = CGRect(x: 900, y: 968, width: 700, height: 32)
        #expect(Geometry.notch(topLeftArea: nil, topRightArea: area) == nil)
        #expect(Geometry.notch(topLeftArea: .zero, topRightArea: area) == nil)
        #expect(Geometry.notch(topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32), topRightArea: .zero) == nil)
        // Areas that overlap describe no housing.
        #expect(Geometry.notch(topLeftArea: CGRect(x: 0, y: 0, width: 1000, height: 32), topRightArea: area) == nil)
        #expect(Geometry.roomRightOfNotch(topRightArea: nil) == nil)
        #expect(Geometry.roomRightOfNotch(topRightArea: .zero) == nil)
    }

    /// An icon that starts left of where the housing ends is cut off by it, or behind it.
    @Test func anItemLeftOfTheHousingsRightEdgeIsClipped() {
        #expect(!Geometry.isClippedByNotch(itemMinX: 960, notch: notched.notch))
        #expect(!Geometry.isClippedByNotch(itemMinX: 900, notch: notched.notch))
        #expect(Geometry.isClippedByNotch(itemMinX: 899.5, notch: notched.notch))
        #expect(Geometry.isClippedByNotch(itemMinX: 800, notch: notched.notch))
        #expect(!Geometry.isClippedByNotch(itemMinX: 800, notch: nil))
    }
}

@Suite struct MenuBarItemTests {
    @Test func eachItemHasANameOfItsOwn() {
        #expect(MenuBarItem.main.autosaveName == "com.ericzakariasson.Cutter.statusItem.main")
        #expect(MenuBarItem.hiddenDivider.autosaveName == "com.ericzakariasson.Cutter.statusItem.hiddenDivider")
        #expect(MenuBarItem.alwaysHiddenDivider.autosaveName == "com.ericzakariasson.Cutter.statusItem.alwaysHiddenDivider")
        #expect(Set(MenuBarItem.allCases.map(\.autosaveName)).count == 3)
        // And each is called something of its own, which is how Cutter finds them again.
        #expect(MenuBarItem.allCases.map(\.accessibilityLabel) == ["Cutter", "Cutter divider for hidden icons", "Cutter divider for icons that stay hidden"])
    }

    @Test func thePlacesAreKeptUnderTheKeysMacOSUses() {
        #expect(MenuBarItem.hiddenDivider.preferredPositionKey == "NSStatusItem Preferred Position com.ericzakariasson.Cutter.statusItem.hiddenDivider")
        #expect(MenuBarItem.main.visibleKey == "NSStatusItem Visible com.ericzakariasson.Cutter.statusItem.main")
    }

    /// With nothing saved, Cutter's icon is pinned at the right end of the other apps'
    /// icons and the dividers follow it leftwards: macOS counts places from the right,
    /// so the smallest number is the rightmost item.
    @Test func withNothingSavedTheItemsArePinnedAtTheRightEnd() {
        #expect(MenuBarItem.seeds(saved: [:]) == [.main: 0, .hiddenDivider: 1, .alwaysHiddenDivider: 2])
        #expect(MenuBarItem.allCases.map(\.pinnedPosition) == [0, 1, 2])
        // A place that is not a number is no place.
        #expect(MenuBarItem.seeds(saved: [.main: .nan]) == [.main: 0, .hiddenDivider: 1, .alwaysHiddenDivider: 2])
        #expect(MenuBarItem.seeds(saved: [.main: .infinity])[.main] == 0)
    }

    /// An item the user has dragged keeps its place, and a divider without one goes
    /// just left of the item before it, wherever that is.
    @Test func aDividerWithoutAPlaceGoesJustLeftOfTheItemBeforeIt() {
        #expect(MenuBarItem.seeds(saved: [.main: 640]) == [.hiddenDivider: 641, .alwaysHiddenDivider: 642])
        #expect(MenuBarItem.seeds(saved: [.main: 640, .hiddenDivider: 900]) == [.alwaysHiddenDivider: 901])
        #expect(MenuBarItem.seeds(saved: [.main: 640, .hiddenDivider: 900, .alwaysHiddenDivider: 1200]).isEmpty)
        // A dragged divider and an icon without a place: the icon is pinned, the
        // divider stays, and the second divider goes beside the first.
        #expect(MenuBarItem.seeds(saved: [.hiddenDivider: 900]) == [.main: 0, .alwaysHiddenDivider: 901])
        #expect(MenuBarItem.seeds(saved: [.alwaysHiddenDivider: 1200]) == [.main: 0, .hiddenDivider: 1])
    }
}

@Suite struct MenuBarHiddenItemTests {
    /// Another app's icon is hidden when it ends where the divider begins, or left of that.
    @Test func anItemLeftOfTheDividerIsHidden() {
        #expect(Geometry.itemIsHidden(itemMaxX: 900, dividerMinX: 951))
        #expect(Geometry.itemIsHidden(itemMaxX: 951, dividerMinX: 951))
        // A point over, as side by side items can be.
        #expect(Geometry.itemIsHidden(itemMaxX: 952, dividerMinX: 951))
        #expect(!Geometry.itemIsHidden(itemMaxX: 990, dividerMinX: 951))
        // While it hides, the divider begins far off the screen, and so do they.
        #expect(Geometry.itemIsHidden(itemMaxX: -5100, dividerMinX: -5040))
        #expect(!Geometry.itemIsHidden(itemMaxX: 1000, dividerMinX: -5040))
    }

    /// Cutter wants its own icon clear of a camera housing by a margin: beside the
    /// housing it is easy to lose.
    @Test func theMarginAroundTheHousingCountsForCuttersOwnIcon() {
        let margin = Geometry.notchMargin
        #expect(margin == 24)
        #expect(Geometry.isClippedByNotch(itemMinX: 907, notch: notched.notch, margin: margin))
        #expect(Geometry.isClippedByNotch(itemMinX: 923.5, notch: notched.notch, margin: margin))
        #expect(!Geometry.isClippedByNotch(itemMinX: 924, notch: notched.notch, margin: margin))
        #expect(!Geometry.isClippedByNotch(itemMinX: 907, notch: notched.notch))
        #expect(!Geometry.isClippedByNotch(itemMinX: 0, notch: nil, margin: margin))
    }
}

/// Which of the items that Accessibility reports are icons out of sight. The divider
/// here is at x 951 to 960 in the laptop display's menu bar; the housing ends at 900.
@Suite struct MenuBarHiddenKindTests {
    private let divider = CGRect(x: 951, y: 975, width: 9, height: 22)
    private let screens = [notched, wide]

    private func kind(_ x: CGFloat, y: CGFloat = 975, width: CGFloat = 24, height: CGFloat = 22, always: CGRect? = nil, divider: CGRect? = nil) -> Geometry.HiddenKind? {
        Geometry.hiddenKind(
            of: CGRect(x: x, y: y, width: width, height: height),
            divider: divider ?? self.divider, alwaysHiddenDivider: always, screens: screens
        )
    }

    @Test func leftOfTheDividerIsHiddenAndRightOfItIsNot() {
        #expect(kind(927) == .hidden)
        #expect(kind(903) == .hidden)
        #expect(kind(1100) == nil)
        #expect(kind(960) == nil)
    }

    /// The items macOS's own menu bar app reports for what it is not showing: no
    /// size, at the corner of the display. They are left of any divider by their
    /// numbers, and are no icons.
    @Test func anItemWithoutASizeIsNoIcon() {
        #expect(kind(0, y: 0, width: 0, height: 0) == nil)
        #expect(kind(0, y: 975, width: 0, height: 0) == nil)
        #expect(kind(927, width: 0) == nil)
        #expect(kind(927, height: 0) == nil)
        // Nor are they "under the camera housing", which begins right of x 0.
        #expect(kind(0, y: 0, width: 0, height: 0, divider: CGRect(x: -5040, y: 975, width: 6000, height: 22)) == nil)
    }

    /// The menu bar is one row. An item elsewhere on a display is not in it.
    @Test func anItemOutsideTheDividersRowIsNoIcon() {
        #expect(kind(927, y: 500) == nil)
        #expect(kind(927, y: 0) == nil)
        #expect(kind(927, y: 2280) == nil)
        // A point or two off, as buttons of different heights are, is the same row.
        #expect(kind(927, y: 976, height: 20) == .hidden)
        #expect(kind(927, y: 973, height: 26) == .hidden)
    }

    @Test func whileTheDividerHidesWhatIsPushedOffIsHidden() {
        let long = CGRect(x: -5040, y: 975, width: 6000, height: 22)
        #expect(kind(-5064, divider: long) == .hidden)
        #expect(kind(-5200, divider: long) == .hidden)
        #expect(kind(1100, divider: long) == nil)
    }

    @Test func leftOfTheSecondDividerIsAlwaysHidden() {
        let second = CGRect(x: 880, y: 975, width: 9, height: 22)
        #expect(kind(910, always: second) == .hidden)
        #expect(kind(850, always: second) == .alwaysHidden)
        #expect(kind(1100, always: second) == nil)
    }

    /// Right of the divider and in the menu bar, an icon that starts left of where
    /// the housing ends is under it.
    @Test func rightOfTheDividerButUnderTheHousingIsBehindIt() {
        let farLeft = CGRect(x: 800, y: 975, width: 9, height: 22)
        #expect(kind(880, divider: farLeft) == .behindHousing)
        #expect(kind(930, divider: farLeft) == nil)
        #expect(kind(770, divider: farLeft) == .hidden)
    }

    /// On a display without a housing nothing is behind one: everything is measured
    /// in that display's row, the divider included.
    @Test func onADisplayWithoutAHousingOnlyTheDividerDecides() {
        let onWide = CGRect(x: 1951, y: 2275, width: 9, height: 22)
        #expect(kind(1900, y: 2275, divider: onWide) == .hidden)
        #expect(kind(2100, y: 2275, divider: onWide) == nil)
        // The same x in the laptop display's row is another row.
        #expect(kind(1900, y: 975, divider: onWide) == nil)
    }
}

/// Where the list of hidden icons hangs.
@Suite struct MenuBarDropdownPlaceTests {
    private let size = CGSize(width: 300, height: 316)
    private let screens = [notched, wide]

    @Test func centredUnderTheIconJustBelowTheMenuBar() {
        let sheet = Geometry.dropdownSheet(size: size, under: CGRect(x: 1200, y: 967, width: 36, height: 33), on: screens)
        #expect(sheet == CGRect(x: 1068, y: 647, width: 300, height: 316))
        #expect(sheet.midX == 1218)
        #expect(sheet.maxY == 963)
    }

    @Test func keptOnTheIconsDisplayAtEitherEdge() {
        let right = Geometry.dropdownSheet(size: size, under: CGRect(x: 1560, y: 967, width: 36, height: 33), on: screens)
        #expect(right.maxX == 1592)
        let left = Geometry.dropdownSheet(size: size, under: CGRect(x: 4, y: 967, width: 36, height: 33), on: screens)
        #expect(left.minX == 8)
    }

    /// On a display that stands above the first and begins left of it, with a menu
    /// bar of another height: that display's numbers decide, not the first one's.
    @Test func onAnotherDisplayByThatDisplaysOwnNumbers() {
        let sheet = Geometry.dropdownSheet(size: size, under: CGRect(x: 2000, y: 2270, width: 36, height: 30), on: screens)
        #expect(sheet.midX == 2018)
        #expect(sheet.maxY == 2266)
        #expect(sheet.minY > 1000)
        let edge = Geometry.dropdownSheet(size: size, under: CGRect(x: 2580, y: 2270, width: 36, height: 30), on: screens)
        #expect(edge.maxX == 2592)
        let far = Geometry.dropdownSheet(size: size, under: CGRect(x: -398, y: 2270, width: 36, height: 30), on: screens)
        #expect(far.minX == -392)
    }

    /// The sheet never reaches up into the menu bar, wherever the anchor says it is.
    @Test func neverOverTheMenuBar() {
        let high = Geometry.dropdownSheet(size: size, under: CGRect(x: 1200, y: 995, width: 36, height: 5), on: screens)
        #expect(high.maxY == 963)
        let onWide = Geometry.dropdownSheet(size: size, under: CGRect(x: 2000, y: 2295, width: 36, height: 5), on: screens)
        #expect(onWide.maxY == 2266)
    }
}

/// How high the list's sheet is, and that its top edge does not depend on that.
@Suite struct MenuBarDropdownHeightGeometryTests {
    private let screens = [notched, wide]
    private let icon = CGRect(x: 1200, y: 967, width: 36, height: 33)
    /// A low display with a Dock along its lower edge: a 30 pt menu bar, and a Dock
    /// 60 pt high.
    private let low = MenuBarScreen(
        frame: CGRect(x: 0, y: 0, width: 1200, height: 400),
        visibleFrame: CGRect(x: 0, y: 60, width: 1200, height: 310)
    )
    private let lowIcon = CGRect(x: 800, y: 370, width: 36, height: 30)

    private func height(_ natural: CGFloat) -> CGFloat {
        Geometry.dropdownHeight(fitting: natural, atMost: 420, under: icon, on: screens)
    }

    @Test(arguments: [95, 127, 228, 419, 420] as [CGFloat])
    func asHighAsWhatIsInIt(_ natural: CGFloat) {
        #expect(height(natural) == natural)
    }

    @Test(arguments: [421, 600, 5_000] as [CGFloat])
    func noHigherThanTheMost(_ natural: CGFloat) {
        #expect(height(natural) == 420)
    }

    /// Both edges of the sheet are on whole points: a part of a point more is a
    /// whole point more, and the most is still the most.
    @Test func inWholePoints() {
        #expect(height(227.2) == 228)
        #expect(height(419.5) == 420)
        #expect(height(420.4) == 420)
    }

    /// On a low display the sheet ends short of the Dock, however much is in it and
    /// whatever the most is.
    @Test func onALowDisplayItEndsShortOfTheLowerEdge() {
        // Its top edge is at 366, 4 pt under the bar. The Dock's top is at 60, and
        // the sheet keeps 8 pt clear of it.
        let capped = Geometry.dropdownHeight(fitting: 600, atMost: 420, under: lowIcon, on: [low])
        #expect(capped == 298)
        let sheet = Geometry.dropdownSheet(size: CGSize(width: 300, height: capped), under: lowIcon, on: [low])
        #expect(sheet.maxY == 366)
        #expect(sheet.minY == 68)
        // What fits is left as it is.
        #expect(Geometry.dropdownHeight(fitting: 200, atMost: 420, under: lowIcon, on: [low]) == 200)
        // The room is that display's own: the same list on a higher display is not cut.
        #expect(Geometry.dropdownHeight(fitting: 600, atMost: 420, under: icon, on: [notched, low]) == 420)
    }

    /// On a display that stands above the first, the room is counted from that
    /// display's lower edge and not from zero.
    @Test func onAnotherDisplayByThatDisplaysOwnNumbers() {
        // Its top edge is at 2266; that display's lower edge is at 1000, and 8 pt are kept clear.
        let onWide = CGRect(x: 2000, y: 2270, width: 36, height: 30)
        #expect(Geometry.dropdownHeight(fitting: 5_000, atMost: 2_000, under: onWide, on: screens) == 1258)
        #expect(Geometry.dropdownHeight(fitting: 5_000, atMost: 420, under: onWide, on: screens) == 420)
    }

    /// It is never so low that nothing fits in it, on however absurd a display.
    @Test func neverLessThanTheLeast() {
        #expect(height(10) == Geometry.dropdownMinimumHeight)
        let slit = MenuBarScreen(frame: CGRect(x: 0, y: 0, width: 1200, height: 90), visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 60))
        let onSlit = CGRect(x: 800, y: 60, width: 36, height: 30)
        #expect(Geometry.dropdownHeight(fitting: 300, atMost: 420, under: onSlit, on: [slit]) == Geometry.dropdownMinimumHeight)
    }

    /// The top edge is the same whatever the height: the sheet grows and shrinks at
    /// the bottom, and stays where it is from side to side.
    @Test func theTopEdgeStaysWhateverTheHeight() {
        #expect(Geometry.dropdownTop(under: icon, on: screens) == 963)
        let heights: [CGFloat] = [80, 95, 228, 316, 420]
        let sheets = heights.map { Geometry.dropdownSheet(size: CGSize(width: 300, height: $0), under: icon, on: screens) }
        for (sheet, height) in zip(sheets, heights) {
            #expect(sheet.maxY == 963)
            #expect(sheet.minY == 963 - height)
            #expect(sheet.minX == sheets[0].minX)
        }
        // Also where the anchor says it is higher than the bar's lower edge.
        #expect(Geometry.dropdownTop(under: CGRect(x: 1200, y: 995, width: 36, height: 5), on: screens) == 963)
        #expect(Geometry.dropdownTop(under: CGRect(x: 2000, y: 2270, width: 36, height: 30), on: screens) == 2266)
    }
}

@Suite struct MenuBarIconClickTests {
    private func route(secondary: Bool = false, control: Bool = false, option: Bool = false, on: Bool = true, always: Bool = false) -> MenuBarIconClick {
        MenuBarIconClick.route(isSecondaryButton: secondary, control: control, option: option, cleanupEnabled: on, alwaysHiddenEnabled: always)
    }

    @Test func aClickOpensTheListAndTheMenuIsOnTheRightButtonOrControl() {
        #expect(route() == .openDropdown)
        #expect(route(secondary: true) == .openMenu)
        #expect(route(control: true) == .openMenu)
        #expect(route(secondary: true, option: true, always: true) == .openMenu)
        #expect(route(control: true, option: true, always: true) == .openMenu)
    }

    @Test func optionShowsEverythingWhereThereIsASecondDivider() {
        #expect(route(option: true, always: true) == .revealAll)
        // Without a second divider there is nothing more to show: the list, as ever.
        #expect(route(option: true, always: false) == .openDropdown)
    }

    @Test func withTheTidyingOffEveryClickOpensTheMenu() {
        #expect(route(on: false) == .openMenu)
        #expect(route(option: true, on: false, always: true) == .openMenu)
        #expect(route(secondary: true, on: false) == .openMenu)
    }
}

@Suite struct MenuBarAutoRehideTests {
    private typealias Delay = MenuBarCleanupConfiguration.AutoRehideDelay

    /// Lets seconds pass, and says after how many of them the icons were to hide.
    private func pass(_ seconds: Int, _ rehide: inout MenuBarAutoRehide, delay: Delay, isHeld: Bool = false) -> Int? {
        var hidAfter: Int?
        for second in 1...seconds {
            let hides = rehide.tick(delay: delay, isHeld: isHeld)
            if hides, hidAfter == nil {
                hidAfter = second
            }
        }
        return hidAfter
    }

    @Test func theIconsHideAfterTheDelayOfSecondsLeftAlone() {
        var rehide = MenuBarAutoRehide()
        #expect(pass(9, &rehide, delay: .tenSeconds) == nil)
        #expect(pass(1, &rehide, delay: .tenSeconds) == 1)
        #expect(rehide.idleSeconds == 10)
    }

    /// A second in which the icons are in use is not counted, and what was counted
    /// before is kept: the count stands still and goes on afterwards.
    @Test func aHeldSecondIsNotCounted() {
        var rehide = MenuBarAutoRehide()
        #expect(pass(4, &rehide, delay: .fiveSeconds) == nil)
        #expect(pass(60, &rehide, delay: .fiveSeconds, isHeld: true) == nil)
        #expect(rehide.idleSeconds == 4)
        #expect(pass(1, &rehide, delay: .fiveSeconds) == 1)
    }

    @Test func offNeverHides() {
        var rehide = MenuBarAutoRehide()
        #expect(pass(120, &rehide, delay: .off) == nil)
        #expect(rehide.idleSeconds == 0)
    }

    @Test func aResetStartsTheCountAgain() {
        var rehide = MenuBarAutoRehide()
        #expect(pass(4, &rehide, delay: .fiveSeconds) == nil)
        rehide.reset()
        #expect(rehide.idleSeconds == 0)
        #expect(pass(4, &rehide, delay: .fiveSeconds) == nil)
        #expect(pass(1, &rehide, delay: .fiveSeconds) == 1)
    }

    @Test func eachDelayTakesItsOwnNumberOfSeconds() {
        for (delay, seconds) in [(Delay.fiveSeconds, 5), (.tenSeconds, 10), (.fifteenSeconds, 15), (.thirtySeconds, 30)] {
            var rehide = MenuBarAutoRehide()
            #expect(pass(60, &rehide, delay: delay) == seconds)
        }
    }
}

@Suite struct MenuBarActionTests {
    @Test func theActionComesLastNeedsNoAccessAndHasNoShortcut() {
        let action = WindowAction.toggleHiddenMenuBarIcons
        #expect(WindowAction.allCases.last == action)
        #expect(action.rawValue == "toggleHiddenMenuBarIcons")
        #expect(action.title == "Toggle Hidden Menu Bar Icons")
        #expect(action.behavior == .toggleHiddenMenuBarIcons)
        #expect(!action.needsAccessibility)
        #expect(!action.movesBetweenDisplays)
        #expect(ShortcutConfiguration.defaultShortcuts[action] == nil)
        #expect(ShortcutConfiguration().shortcut(for: action) == nil)
        #expect(ShortcutConfiguration.defaultShortcuts.count == 8)
    }

    @Test func aChosenShortcutIsKept() throws {
        var configuration = ShortcutConfiguration()
        let combo = KeyCombo(keyCode: 46, modifiers: [.control, .option])
        let displaced = configuration.setShortcut(combo, for: .toggleHiddenMenuBarIcons)
        #expect(displaced == nil)
        let decoded = try JSONDecoder().decode(ShortcutConfiguration.self, from: JSONEncoder().encode(configuration))
        #expect(decoded.shortcut(for: .toggleHiddenMenuBarIcons) == combo)
        #expect(decoded.assignments.count == 9)
    }
}
