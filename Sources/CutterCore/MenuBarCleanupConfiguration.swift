import Foundation

/// How Cutter tidies the menu bar: whether it does, and when the hidden icons show.
///
/// The icons are hidden by a divider that Cutter puts in the menu bar. Icons left of the
/// divider are the hidden ones. Hiding makes the divider so long that it pushes them
/// off the screen; showing makes it short again. Nothing is done to the other apps'
/// icons themselves, and no permission is involved.
public struct MenuBarCleanupConfiguration: Codable, Equatable, Sendable {
    /// How long shown icons stay before they are hidden again.
    public enum AutoRehideDelay: Int, Codable, CaseIterable, Sendable {
        case off = 0
        case fiveSeconds = 5
        case tenSeconds = 10
        case fifteenSeconds = 15
        case thirtySeconds = 30

        /// Nil when the icons stay until they are hidden by hand.
        public var seconds: TimeInterval? {
            self == .off ? nil : TimeInterval(rawValue)
        }

        public var title: String {
            self == .off ? "Off" : "\(rawValue) seconds"
        }
    }

    /// Whether Cutter has a divider in the menu bar at all.
    public var isEnabled = true
    public var autoRehideDelay = AutoRehideDelay.tenSeconds
    /// Whether there is a second divider, for icons that stay hidden when the others show.
    public var alwaysHiddenEnabled = false
    /// Show the hidden icons when the pointer rests in the menu bar.
    public var revealOnHover = false
    /// Show the hidden icons on scrolling down in the menu bar, and hide them on scrolling up.
    public var revealOnScroll = false
    /// Hide the icons when Cutter starts.
    public var collapseOnLaunch = true

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case isEnabled, autoRehideDelay, alwaysHiddenEnabled, revealOnHover, revealOnScroll, collapseOnLaunch
    }

    /// What is missing, or cannot be read, keeps its default: a setting added later
    /// does not throw away the ones saved before it.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MenuBarCleanupConfiguration()
        isEnabled = (try? values.decode(Bool.self, forKey: .isEnabled)) ?? defaults.isEnabled
        autoRehideDelay = (try? values.decode(AutoRehideDelay.self, forKey: .autoRehideDelay)) ?? defaults.autoRehideDelay
        alwaysHiddenEnabled = (try? values.decode(Bool.self, forKey: .alwaysHiddenEnabled)) ?? defaults.alwaysHiddenEnabled
        revealOnHover = (try? values.decode(Bool.self, forKey: .revealOnHover)) ?? defaults.revealOnHover
        revealOnScroll = (try? values.decode(Bool.self, forKey: .revealOnScroll)) ?? defaults.revealOnScroll
        collapseOnLaunch = (try? values.decode(Bool.self, forKey: .collapseOnLaunch)) ?? defaults.collapseOnLaunch
    }
}

/// Loads and saves the menu bar settings. `UserDefaults` in the app; memory in tests.
public struct MenuBarCleanupStore {
    private let storage: ShortcutStorage
    private let key: String

    public init(storage: ShortcutStorage = UserDefaults.standard, key: String = "menuBarCleanup") {
        self.storage = storage
        self.key = key
    }

    /// The saved settings, or the defaults when nothing readable is saved.
    public func load() -> MenuBarCleanupConfiguration {
        guard let data = storage.data(forKey: key),
              let configuration = try? JSONDecoder().decode(MenuBarCleanupConfiguration.self, from: data)
        else {
            return MenuBarCleanupConfiguration()
        }
        return configuration
    }

    public func save(_ configuration: MenuBarCleanupConfiguration) {
        guard let data = try? JSONEncoder().encode(configuration) else {
            return
        }
        storage.setData(data, forKey: key)
    }
}

/// Cutter's items in the menu bar. Each has a name of its own under which macOS keeps
/// its place, so that the three keep their order from one launch to the next.
public enum MenuBarItem: String, CaseIterable, Sendable {
    /// Cutter's icon. Everything right of the divider, the icon included, always shows.
    case main
    /// The divider. Icons left of it are hidden.
    case hiddenDivider
    /// The second divider, left of the first. Icons left of it stay hidden when the
    /// others are shown.
    case alwaysHiddenDivider

    public var autosaveName: String {
        "com.ericzakariasson.Cutter.statusItem.\(rawValue)"
    }

    /// What the item is called to Accessibility, which is also how Cutter finds its own
    /// items again among the menu bar items that Accessibility reports.
    public var accessibilityLabel: String {
        switch self {
        case .main: return "Cutter"
        case .hiddenDivider: return "Cutter divider for hidden icons"
        case .alwaysHiddenDivider: return "Cutter divider for icons that stay hidden"
        }
    }

    /// The key macOS keeps the item's place under, in the app's own settings. The
    /// number counts from the right end of the menu bar: a larger one is further left.
    public var preferredPositionKey: String {
        "NSStatusItem Preferred Position \(autosaveName)"
    }

    /// The key macOS keeps under whether the item is in the menu bar at all.
    public var visibleKey: String {
        "NSStatusItem Visible \(autosaveName)"
    }

    /// Where an item goes when macOS has no place for it and nothing else to go by:
    /// Cutter's icon at the right end of the other apps' icons, the divider just left
    /// of it, and the always-hidden divider left of that. macOS counts places from the
    /// right, so the smallest number is the rightmost item. Kept at that end, Cutter's
    /// icon is as far from a camera housing as an icon can be.
    public var pinnedPosition: Double {
        switch self {
        case .main: return 0
        case .hiddenDivider: return 1
        case .alwaysHiddenDivider: return 2
        }
    }

    /// Places for the items that have none, from the places that are known. Cutter's
    /// icon gets its pinned place. A divider gets the place one further left than the
    /// item before it, which puts it just left of that item wherever the user has
    /// dragged it. An item that has a place keeps it.
    public static func seeds(saved: [MenuBarItem: Double]) -> [MenuBarItem: Double] {
        var seeds: [MenuBarItem: Double] = [:]
        var before = MenuBarItem.main.pinnedPosition
        for item in [MenuBarItem.main, .hiddenDivider, .alwaysHiddenDivider] {
            if let place = saved[item], place.isFinite {
                before = place
            } else {
                let seed = item == .main ? item.pinnedPosition : before + 1
                seeds[item] = seed
                before = seed
            }
        }
        return seeds
    }
}

/// What a click on Cutter's icon does.
public enum MenuBarIconClick: Equatable, Sendable {
    /// Open the list of the hidden icons under Cutter's icon, or close it.
    case openDropdown
    /// Show everything in the menu bar, the always-hidden icons included.
    case revealAll
    case openMenu

    /// With the tidying on, a click on the icon opens the list of the hidden icons, and
    /// Cutter's menu is on the right button, or the left one with Control as everywhere
    /// on macOS. With it off, every click opens the menu, as it did before.
    public static func route(
        isSecondaryButton: Bool,
        control: Bool,
        option: Bool,
        cleanupEnabled: Bool,
        alwaysHiddenEnabled: Bool
    ) -> MenuBarIconClick {
        guard cleanupEnabled, !isSecondaryButton, !control else {
            return .openMenu
        }
        return option && alwaysHiddenEnabled ? .revealAll : .openDropdown
    }
}

/// The sums behind the tidying, kept apart from AppKit so that they can be tested.
/// Rectangles are as AppKit has them: the origin at the bottom left, y going up.
public enum MenuBarCleanupGeometry {
    /// A divider that hides is never shorter than this.
    public static let minimumCollapsedLength: CGFloat = 500
    /// And never longer: a much longer item has made the menu bar use memory without end.
    public static let maximumCollapsedLength: CGFloat = 10_000

    /// How long a divider is made to push the icons left of it off every screen: twice
    /// the width of the widest one. The widest, not the one in use: every display shows
    /// the same items, and a length fit for a narrow display would leave the hidden
    /// icons showing on a wider one.
    public static func collapsedLength(screenWidths: [CGFloat]) -> CGFloat {
        let widest = screenWidths.filter(\.isFinite).max() ?? 0
        return max(minimumCollapsedLength, min(widest * 2, maximumCollapsedLength))
    }

    /// A divider is hiding when it is longer than it is when it shows. Asked of the
    /// length itself, so that nothing else has to remember it.
    public static func isCollapsed(length: CGFloat, expandedLength: CGFloat) -> Bool {
        length > expandedLength
    }

    /// Whether the divider is left of Cutter's icon. Only then may it hide: one that
    /// was dragged to the right of the icon would push the icon off the screen too.
    public static func dividerIsLeftOfAnchor(dividerMaxX: CGFloat, anchorMinX: CGFloat) -> Bool {
        dividerMaxX <= anchorMinX
    }

    /// The same, for two items that may be reported on different displays: each is
    /// measured from the right edge of the display it is on, where the items begin.
    public static func dividerIsLeftOfAnchor(
        divider: CGRect, onScreen dividerScreen: CGRect?,
        anchor: CGRect, onScreen anchorScreen: CGRect?
    ) -> Bool {
        guard let dividerScreen, let anchorScreen else {
            return dividerIsLeftOfAnchor(dividerMaxX: divider.maxX, anchorMinX: anchor.minX)
        }
        return dividerIsLeftOfAnchor(
            dividerMaxX: divider.maxX - dividerScreen.maxX,
            anchorMinX: anchor.minX - anchorScreen.maxX
        )
    }

    /// The display a rectangle is on: the one that holds its middle.
    public static func screen(holding rect: CGRect, among screens: [CGRect]) -> CGRect? {
        screens.first { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }
    }

    /// How high the menu bar is on a display: what the display's usable area leaves
    /// free at the top, or the height of the camera housing where that is more. Not
    /// the status bar's own "thickness", which says 22 points on any display.
    public static func menuBarHeight(frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat) -> CGFloat {
        max(frame.maxY - visibleFrame.maxY, safeAreaTop, 0)
    }

    /// The menu bar's rectangle at the top of a display.
    public static func menuBarRect(frame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// Whether a point is in a display's menu bar. The top edge counts: the pointer
    /// pushed against the top of the screen is there.
    public static func isPoint(_ point: CGPoint, inMenuBarOf frame: CGRect, height: CGFloat) -> Bool {
        height > 0 && point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.maxY - height && point.y <= frame.maxY
    }

    /// Where the camera housing is on a display that has one: from the end of the area
    /// left of it to the start of the area right of it.
    public static func notch(topLeftArea: CGRect?, topRightArea: CGRect?) -> ClosedRange<CGFloat>? {
        guard let topLeftArea, let topRightArea, !topLeftArea.isEmpty, !topRightArea.isEmpty,
              topLeftArea.maxX <= topRightArea.minX
        else {
            return nil
        }
        return topLeftArea.maxX...topRightArea.minX
    }

    /// How much of the menu bar lies right of the camera housing, which is all the
    /// room the icons have on such a display. Nil on a display without one.
    public static func roomRightOfNotch(topRightArea: CGRect?) -> CGFloat? {
        guard let topRightArea, !topRightArea.isEmpty else {
            return nil
        }
        return topRightArea.width
    }

    /// How much room Cutter wants between a camera housing and its own icon. An icon
    /// closer than this is taken to be out of view: right beside the housing it is
    /// easy to lose, and macOS may not draw it.
    public static let notchMargin: CGFloat = 24

    /// Whether an item starts left of where the housing ends, and so is cut off by it
    /// or hidden behind it. With a margin, also whether it starts closer to the housing
    /// than that.
    public static func isClippedByNotch(itemMinX: CGFloat, notch: ClosedRange<CGFloat>?, margin: CGFloat = 0) -> Bool {
        guard let notch else {
            return false
        }
        return itemMinX < notch.upperBound + margin
    }

    /// Whether another app's item is left of Cutter's divider, and so is one of the
    /// hidden ones. Both are measured along the same menu bar.
    public static func itemIsHidden(itemMaxX: CGFloat, dividerMinX: CGFloat) -> Bool {
        itemMaxX <= dividerMinX + 1
    }

    /// Why another app's menu bar item is out of sight.
    public enum HiddenKind: Equatable, Sendable {
        /// Left of the divider.
        case hidden
        /// Left of the always-hidden divider too.
        case alwaysHidden
        /// Right of the divider, but under a camera housing.
        case behindHousing
    }

    /// Whether an item that Accessibility reports is one of the icons Cutter's list is
    /// for, and why it is out of sight. Nil for everything else.
    ///
    /// What Accessibility reports as menu bar items is more than the icons in the menu
    /// bar. Some apps, macOS's own Control Center among them, also report items with
    /// no size, parked at a corner of the display. So an item counts only when it has
    /// a size and stands in the same row as Cutter's divider, which is the menu bar.
    /// Only then is it asked on which side of the divider it is, or whether it is
    /// under a camera housing.
    ///
    /// All the rectangles come from the same place, the divider's too: macOS reports
    /// each item once, for one display's menu bar, and comparing an item with a
    /// divider measured on another display's would compare two different rows.
    public static func hiddenKind(
        of item: CGRect, divider: CGRect, alwaysHiddenDivider: CGRect? = nil, screens: [MenuBarScreen]
    ) -> HiddenKind? {
        guard item.width >= 1, item.height >= 1, divider.height > 0,
              abs(item.midY - divider.midY) <= max(item.height, divider.height) / 2
        else {
            return nil
        }
        if itemIsHidden(itemMaxX: item.maxX, dividerMinX: divider.minX) {
            if let alwaysHiddenDivider, itemIsHidden(itemMaxX: item.maxX, dividerMinX: alwaysHiddenDivider.minX) {
                return .alwaysHidden
            }
            return .hidden
        }
        let middle = CGPoint(x: item.midX, y: item.midY)
        if let screen = screens.first(where: { $0.hasInMenuBar(middle) }),
           isClippedByNotch(itemMinX: item.minX, notch: screen.notch) {
            return .behindHousing
        }
        return nil
    }

    /// Where the list of hidden icons hangs: a sheet of this size just under the menu
    /// bar, centred under Cutter's icon and kept on the icon's display. Returns the
    /// sheet's rectangle.
    public static func dropdownSheet(
        size: CGSize, under anchor: CGRect, on screens: [MenuBarScreen], gap: CGFloat = 4, inset: CGFloat = 8
    ) -> CGRect {
        var minX = anchor.midX - size.width / 2
        if let screen = dropdownScreen(under: anchor, on: screens) {
            minX = max(min(minX, screen.frame.maxX - inset - size.width), screen.frame.minX + inset)
        }
        let top = dropdownTop(under: anchor, on: screens, gap: gap)
        return CGRect(x: minX.rounded(), y: top - size.height, width: size.width, height: size.height)
    }

    /// Where the top edge of the list's sheet is: the gap below the menu bar. It does
    /// not depend on how high the sheet is, so a sheet that changes height keeps its
    /// top edge and grows or shrinks at the bottom.
    public static func dropdownTop(under anchor: CGRect, on screens: [MenuBarScreen], gap: CGFloat = 4) -> CGFloat {
        var top = anchor.minY - gap
        if let screen = dropdownScreen(under: anchor, on: screens) {
            top = min(top, screen.frame.maxY - screen.menuBarHeight - gap)
        }
        return top.rounded()
    }

    /// The least the list's sheet is ever high, whatever the display.
    public static let dropdownMinimumHeight: CGFloat = 80

    /// How high the list's sheet is: as high as what is in it, and no higher than
    /// the most it may be. It also ends short of the lower edge of what the display
    /// has free, the Dock left out, so that all of it is on the display however low
    /// the display is. In whole points, so that both its edges are.
    public static func dropdownHeight(
        fitting natural: CGFloat, atMost maximum: CGFloat, under anchor: CGRect, on screens: [MenuBarScreen],
        gap: CGFloat = 4, inset: CGFloat = 8
    ) -> CGFloat {
        var height = min(natural.rounded(.up), maximum)
        if let screen = dropdownScreen(under: anchor, on: screens) {
            let room = dropdownTop(under: anchor, on: screens, gap: gap) - (screen.visibleFrame.minY + inset)
            height = min(height, room.rounded(.down))
        }
        return max(height, dropdownMinimumHeight)
    }

    /// The display the list hangs on: the one its anchor is on.
    private static func dropdownScreen(under anchor: CGRect, on screens: [MenuBarScreen]) -> MenuBarScreen? {
        let middle = CGPoint(x: anchor.midX, y: anchor.midY)
        return screens.first(where: { $0.frame.contains(middle) }) ?? screens.first
    }

    /// Where the pointer has to be for resting or scrolling to show the hidden icons:
    /// in the menu bar, on the half where the icons are. The other half has the menus
    /// of the app in front.
    public static func isPoint(_ point: CGPoint, inIconHalfOfMenuBarOf frame: CGRect, height: CGFloat) -> Bool {
        isPoint(point, inMenuBarOf: frame, height: height) && point.x >= frame.midX
    }
}

/// What Cutter needs to know of a display to work with its menu bar.
public struct MenuBarScreen: Equatable, Sendable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    /// How far the camera housing reaches down from the top; 0 without one.
    public var safeAreaTop: CGFloat
    /// The free areas beside the camera housing; nil on a display without one.
    public var topLeftArea: CGRect?
    public var topRightArea: CGRect?

    public init(frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat = 0, topLeftArea: CGRect? = nil, topRightArea: CGRect? = nil) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.topLeftArea = topLeftArea
        self.topRightArea = topRightArea
    }

    public var menuBarHeight: CGFloat {
        MenuBarCleanupGeometry.menuBarHeight(frame: frame, visibleFrame: visibleFrame, safeAreaTop: safeAreaTop)
    }

    public var notch: ClosedRange<CGFloat>? {
        MenuBarCleanupGeometry.notch(topLeftArea: topLeftArea, topRightArea: topRightArea)
    }

    public var roomRightOfNotch: CGFloat? {
        notch == nil ? nil : MenuBarCleanupGeometry.roomRightOfNotch(topRightArea: topRightArea)
    }

    public func hasInMenuBar(_ point: CGPoint) -> Bool {
        MenuBarCleanupGeometry.isPoint(point, inMenuBarOf: frame, height: menuBarHeight)
    }

    public func hasInIconHalfOfMenuBar(_ point: CGPoint) -> Bool {
        MenuBarCleanupGeometry.isPoint(point, inIconHalfOfMenuBarOf: frame, height: menuBarHeight)
    }
}

/// Counts the seconds the shown icons have been left alone, to hide them again.
///
/// It is moved on once a second while icons are shown. A second in which something
/// holds the count, Cutter's menu being open, its settings, or the pointer being in
/// the menu bar, is not counted, so the icons stay while they are being used.
public struct MenuBarAutoRehide: Equatable, Sendable {
    public private(set) var idleSeconds: TimeInterval = 0

    public init() {}

    public mutating func reset() {
        idleSeconds = 0
    }

    /// Moves on by a second. True when the icons have been left alone long enough.
    public mutating func tick(delay: MenuBarCleanupConfiguration.AutoRehideDelay, isHeld: Bool) -> Bool {
        guard let seconds = delay.seconds else {
            idleSeconds = 0
            return false
        }
        if !isHeld {
            idleSeconds += 1
        }
        return idleSeconds >= seconds
    }
}
