import AppKit
import CutterCore

/// One of Cutter's dividers in the menu bar, as the controller works with it. The real
/// one is a status item; tests have their own, and put nothing in the menu bar.
protocol MenuBarDividerItem: AnyObject {
    /// How much of the menu bar the divider takes, in points.
    var length: CGFloat { get }
    /// Where the divider is on screen, or nil while macOS has not laid it out.
    var frame: CGRect? { get }
    /// Makes the divider short and visible: the icons left of it show.
    func showExpanded()
    /// Makes the divider this long, and invisible: the icons left of it are pushed off
    /// the screen.
    func showCollapsed(length: CGFloat)
    /// Takes the divider out of the menu bar.
    func remove()
}

/// Where macOS keeps the places of Cutter's items: the app's own settings.
protocol MenuBarItemDefaults: AnyObject {
    func double(forKey key: String) -> Double?
    func bool(forKey key: String) -> Bool?
    func set(_ value: Double, forKey key: String)
    func remove(forKey key: String)
}

extension UserDefaults: MenuBarItemDefaults {
    func double(forKey key: String) -> Double? {
        (object(forKey: key) as? NSNumber)?.doubleValue
    }

    func bool(forKey key: String) -> Bool? {
        (object(forKey: key) as? NSNumber)?.boolValue
    }

    func set(_ value: Double, forKey key: String) {
        set(value as NSNumber, forKey: key)
    }

    func remove(forKey key: String) {
        removeObject(forKey: key)
    }
}

extension MenuBarItemDefaults {
    func position(of item: MenuBarItem) -> Double? {
        double(forKey: item.preferredPositionKey)
    }

    /// Before an item is made: a saved "not in the menu bar" is dropped. macOS would
    /// make the item without a place and forget the place it had, and an item of
    /// Cutter's that is not in the menu bar cannot be brought back from anywhere.
    func prepare(_ item: MenuBarItem) {
        if bool(forKey: item.visibleKey) == false {
            remove(forKey: item.visibleKey)
        }
    }
}

/// Hides the menu bar icons left of Cutter's divider, and shows them again.
///
/// The divider is a status item of Cutter's own. To hide, it is made about twice as long
/// as the widest display, which pushes every icon left of it off the screen; to show,
/// it is made short again. That is all there is to it: no other app's icon is touched,
/// nothing is read from the screen, and no permission is needed.
///
/// What keeps it safe:
/// - A divider hides only while it is left of Cutter's icon. One dragged to the right
///   of the icon would push the icon, the only way back, off the screen too.
/// - The dividers are always in the menu bar. They are never hidden by taking them out.
/// - While it hides, a divider's button is see-through and switched off, so that the
///   menu bar draws nothing for it and it takes no clicks along its length.
/// - A moment after hiding, Cutter looks where its own icon is. If the icon is no
///   longer in view, the hiding is undone.
/// - On quitting, the dividers are made short first.
///
/// Whether icons are hidden is asked of the divider's length, and kept nowhere else.
final class MenuBarCleanupController {
    /// How long a divider is while it shows: the width of its mark.
    static let expandedLength: CGFloat = 9
    /// How long the pointer rests in the menu bar before the icons show.
    static let hoverDwell: TimeInterval = 0.4
    /// How long after hiding Cutter looks whether its own icon is still in view.
    static let iconCheckDelay: TimeInterval = 0.3
    /// How long macOS is given to lay out an item that was just put in the menu bar.
    static let layoutDelay: TimeInterval = 0.5
    /// How far a divider's right end may reach over the icon's left edge and still
    /// count as left of it: the items stand side by side, and their edges can be a
    /// fraction of a point apart either way. A divider right of the icon is a whole
    /// icon's width off, far more than this.
    static let orderTolerance: CGFloat = 1

    enum State: Equatable {
        /// No divider is in the menu bar.
        case off
        /// The icons left of the divider are hidden.
        case collapsed
        /// They show; the always-hidden ones, if there are any, do not.
        case expanded
        /// Everything shows.
        case expandedAll
    }

    /// Everything the controller does to the world, replaceable in tests.
    struct Environment {
        var makeDivider: (MenuBarItem) -> MenuBarDividerItem = { StatusItemDivider(item: $0) }
        /// Where Cutter's icon is on screen.
        var anchorFrame: () -> CGRect? = { nil }
        /// Takes Cutter's icon out of the menu bar, and puts it in again. Between the
        /// two it is given a place, which macOS reads when an item is put in.
        var removeAnchor: () -> Void = {}
        var installAnchor: () -> Void = {}
        /// Where another app's item is now, asked of the item itself.
        var extraFrame: (OtherMenuBarItem) -> CGRect? = { $0.element.flatMap(MenuBarExtrasScanner.frame(of:)) }
        /// Presses another app's item, as a click on it would, and says on the main
        /// thread whether it took the press. The pressing waits for the item's menu to
        /// close, so it is done on a queue of its own.
        var press: (OtherMenuBarItem, @escaping (Bool) -> Void) -> Void = { extra, done in
            guard let element = extra.element else {
                done(false)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let pressed = MenuBarExtrasScanner.press(element)
                DispatchQueue.main.async {
                    done(pressed)
                }
            }
        }
        /// Brings an app forward, for an item that takes no press.
        var bringForward: (pid_t) -> Void = { NSRunningApplication(processIdentifier: $0)?.activate() }
        var screens: () -> [MenuBarScreen] = { MenuBarCleanupController.currentScreens() }
        var pointer: () -> CGPoint = { NSEvent.mouseLocation }
        var isSettingsOpen: () -> Bool = { false }
        /// Whether the list of hidden icons is open under Cutter's icon.
        var isDropdownOpen: () -> Bool = { false }
        /// Calls back once a second until the returned closure is called.
        var everySecond: (@escaping () -> Void) -> () -> Void = { tick in
            let timer = Timer(timeInterval: 1, repeats: true) { _ in tick() }
            RunLoop.main.add(timer, forMode: .common)
            return { timer.invalidate() }
        }
        var after: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        /// Watches the pointer and the scroll wheel, whichever is asked for, until the
        /// returned closure is called. Watching sees where the pointer is and which way
        /// a scroll went, and nothing of what is clicked or typed.
        var watch: (_ moves: Bool, _ scrolls: Bool, _ moved: @escaping () -> Void, _ scrolled: @escaping (_ down: Bool) -> Void) -> () -> Void
            = MenuBarCleanupController.watchPointer
        var defaults: MenuBarItemDefaults = UserDefaults.standard
        /// A line for the settings window about why nothing is hidden, or nil.
        var notice: (String?) -> Void = { _ in }
        /// Numbers about Cutter's own items only. Nothing about any other app's.
        var log: (String) -> Void = { NSLog("Cutter: menu bar: %@", $0) }
    }

    var environment: Environment
    private(set) var configuration: MenuBarCleanupConfiguration
    /// Whether Cutter's menu is open, which holds the count to hiding again.
    var isMenuOpen = false

    private var hidden: MenuBarDividerItem?
    private var alwaysHidden: MenuBarDividerItem?
    private var rehide = MenuBarAutoRehide()
    private var stopTicking: (() -> Void)?
    private var stopWatching: (() -> Void)?
    private var isWaitingForDwell = false
    /// Whether another app's item is being pressed, which holds the count: its menu is open.
    private(set) var isPressing = false

    init(configuration: MenuBarCleanupConfiguration, environment: Environment = Environment()) {
        self.configuration = configuration
        self.environment = environment
    }

    // MARK: - What is shown

    var state: State {
        guard let hidden else {
            return .off
        }
        if isCollapsed(hidden) {
            return .collapsed
        }
        if let alwaysHidden, isCollapsed(alwaysHidden) {
            return .expanded
        }
        return .expandedAll
    }

    private func isCollapsed(_ divider: MenuBarDividerItem) -> Bool {
        MenuBarCleanupGeometry.isCollapsed(length: divider.length, expandedLength: Self.expandedLength)
    }

    /// How long a hiding divider is, for the displays there are now.
    var collapsedLength: CGFloat {
        MenuBarCleanupGeometry.collapsedLength(screenWidths: environment.screens().map(\.frame.width))
    }

    // MARK: - Starting and stopping

    /// Puts the dividers in the menu bar, if the tidying is on, and hides the icons
    /// once macOS has laid the dividers out, if that is wanted at launch.
    func start() {
        guard configuration.isEnabled else {
            environment.log("off")
            return
        }
        install()
        hideOnceLaidOut(triesLeft: 6, everything: configuration.collapseOnLaunch)
    }

    /// Before Cutter quits: the dividers are made short, so that nothing is left pushed
    /// off the screen. They stay in the menu bar until the process ends; taking them
    /// out would make macOS forget their places.
    func prepareForTermination() {
        stopCounting()
        stopWatching?()
        stopWatching = nil
        guard hidden != nil else {
            return
        }
        hidden?.showExpanded()
        alwaysHidden?.showExpanded()
        environment.log("quitting: dividers made short")
    }

    /// The settings changed.
    func apply(_ new: MenuBarCleanupConfiguration) {
        let old = configuration
        configuration = new
        if new.isEnabled != old.isEnabled {
            if new.isEnabled {
                // Shown, so that the divider can be seen and icons dragged past it, and
                // hidden again by the usual count once the settings are closed.
                install()
                startCounting()
            } else {
                uninstall()
            }
        } else if new.isEnabled, new.alwaysHiddenEnabled != old.alwaysHiddenEnabled {
            if new.alwaysHiddenEnabled {
                addAlwaysHiddenDivider()
            } else {
                removeAlwaysHiddenDivider()
            }
        }
        if new.autoRehideDelay != old.autoRehideDelay {
            rehide.reset()
        }
        updateWatching()
    }

    private func uninstall() {
        stopCounting()
        stopWatching?()
        stopWatching = nil
        // Short first, then out: the icons are back before the dividers go.
        hidden?.showExpanded()
        alwaysHidden?.showExpanded()
        remove(&alwaysHidden, .alwaysHiddenDivider, keepingItsPlace: true)
        remove(&hidden, .hiddenDivider, keepingItsPlace: true)
        environment.notice(nil)
        environment.log("off: dividers taken out")
    }

    private func addAlwaysHiddenDivider() {
        guard hidden != nil, alwaysHidden == nil else {
            return
        }
        seedFromKnownPlaces()
        let divider = environment.makeDivider(.alwaysHiddenDivider)
        alwaysHidden = divider
        if state == .collapsed {
            // Out of sight behind the other divider already; it hides with it.
            divider.showCollapsed(length: collapsedLength)
        } else {
            divider.showExpanded()
        }
        environment.log("second divider added")
    }

    private func removeAlwaysHiddenDivider() {
        alwaysHidden?.showExpanded()
        remove(&alwaysHidden, .alwaysHiddenDivider, keepingItsPlace: true)
        environment.log("second divider taken out")
    }

    /// Taking a status item out makes macOS forget where it was. When the divider is to
    /// come back to the same place, the place is put back after it has gone.
    private func remove(_ divider: inout MenuBarDividerItem?, _ item: MenuBarItem, keepingItsPlace: Bool) {
        let place = environment.defaults.position(of: item)
        divider?.remove()
        divider = nil
        if keepingItsPlace {
            if let place {
                environment.defaults.set(place, forKey: item.preferredPositionKey)
            }
        } else {
            environment.defaults.remove(forKey: item.preferredPositionKey)
        }
    }

    /// Forgets where Cutter's items were dragged to and puts them back where they
    /// start out: the icon at the right end of the other apps' icons, the dividers
    /// just left of it. Everything shows afterwards.
    func resetDividerPositions() {
        guard hidden != nil else {
            return
        }
        stopCounting()
        hidden?.showExpanded()
        alwaysHidden?.showExpanded()
        remove(&alwaysHidden, .alwaysHiddenDivider, keepingItsPlace: false)
        remove(&hidden, .hiddenDivider, keepingItsPlace: false)
        environment.removeAnchor()
        environment.defaults.remove(forKey: MenuBarItem.main.preferredPositionKey)
        install()
        environment.notice(nil)
        environment.log("places reset")
        environment.after(Self.layoutDelay) { [weak self] in
            self?.logGeometry("after the reset")
        }
    }

    // MARK: - Where the dividers go

    /// Puts the dividers in the menu bar.
    ///
    /// An item the user has dragged somewhere goes back there: macOS keeps its place.
    /// One without a place is given one first. Cutter's icon goes to the right end of
    /// the other apps' icons, where it is far from a camera housing and where hiding
    /// can never reach it; a divider goes just left of the item before it. An icon
    /// that is already in the menu bar without a place is taken out and put in again,
    /// since macOS reads an item's place when the item is put in.
    private func install() {
        guard hidden == nil else {
            return
        }
        let iconHadNoPlace = environment.defaults.position(of: .main) == nil
        if iconHadNoPlace {
            environment.removeAnchor()
        }
        Self.seedPlaces(in: environment.defaults)
        if iconHadNoPlace {
            environment.installAnchor()
        }
        hidden = environment.makeDivider(.hiddenDivider)
        hidden?.showExpanded()
        if configuration.alwaysHiddenEnabled {
            alwaysHidden = environment.makeDivider(.alwaysHiddenDivider)
            alwaysHidden?.showExpanded()
        }
        updateWatching()
        environment.log("on: \(alwaysHidden == nil ? "1 divider" : "2 dividers") in the menu bar, \(Self.format(Self.expandedLength)) pt each while showing")
    }

    /// Gives each of Cutter's items that has no place one, where macOS reads it. Also
    /// called before Cutter's icon is first put in the menu bar.
    static func seedPlaces(in defaults: MenuBarItemDefaults) {
        var saved: [MenuBarItem: Double] = [:]
        for item in MenuBarItem.allCases {
            saved[item] = defaults.position(of: item)
        }
        for (item, seed) in MenuBarItem.seeds(saved: saved) {
            defaults.set(seed, forKey: item.preferredPositionKey)
        }
    }

    private func seedFromKnownPlaces() {
        Self.seedPlaces(in: environment.defaults)
    }

    /// Whether the divider, while it shows, is under a camera housing: on such a
    /// display the menu bar is then full, and the divider cannot be seen or dragged.
    private var dividerIsUnderAHousing: Bool {
        guard let hidden, !isCollapsed(hidden), let frame = hidden.frame else {
            return false
        }
        let screens = environment.screens()
        guard let screen = screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else {
            return false
        }
        return MenuBarCleanupGeometry.isClippedByNotch(itemMinX: frame.minX, notch: screen.notch)
    }

    static let housingNotice = "On the display with a camera housing the menu bar is full, and the divider is under the housing, where it cannot be seen or dragged. Arrange the icons on a display without one."

    // MARK: - Showing and hiding

    /// Shows the hidden icons, or hides them again.
    func toggle() {
        switch state {
        case .off:
            break
        case .collapsed:
            expand(everything: false)
        case .expanded, .expandedAll:
            collapse()
        }
    }

    /// Shows everything, the always-hidden icons included, until the next hiding.
    func revealAll() {
        guard state != .off else {
            return
        }
        expand(everything: true)
    }

    private func expand(everything: Bool) {
        guard let hidden else {
            return
        }
        if everything {
            alwaysHidden?.showExpanded()
        }
        hidden.showExpanded()
        environment.log(state == .expandedAll && alwaysHidden != nil ? "showing everything" : "showing the hidden icons")
        startCounting()
        environment.after(Self.iconCheckDelay) { [weak self] in
            guard let self, self.state == .expanded || self.state == .expandedAll else {
                return
            }
            self.logGeometry("while showing")
            if !self.iconIsInView {
                self.environment.notice(Self.besideHousingNotice)
                self.environment.log("Cutter's icon is not clear of the camera housing")
            }
        }
    }

    /// Hides the icons left of the divider. Does nothing, and says why, when the
    /// divider is not left of Cutter's icon or macOS has not said where the two are.
    @discardableResult
    func collapse() -> Bool {
        guard let hidden else {
            return false
        }
        switch order(of: hidden) {
        case .unknown:
            environment.log("not hiding: macOS has not laid the divider out yet")
            return false
        case .rightOfIcon:
            stopCounting()
            environment.notice("The divider is right of Cutter's icon, so nothing is hidden. Hold ⌘ and drag it to the left of the icon, or use Reset positions.")
            environment.log("not hiding: the divider is right of Cutter's icon")
            return false
        case .leftOfIcon:
            break
        }
        let length = collapsedLength
        // Asked while the divider still shows where it stands.
        var notice: String? = dividerIsUnderAHousing ? Self.housingNotice : nil
        if let alwaysHidden, !isCollapsed(alwaysHidden) {
            if order(of: alwaysHidden) == .leftOfIcon, isLeft(alwaysHidden, of: hidden) {
                alwaysHidden.showCollapsed(length: length)
            } else {
                notice = "The always-hidden divider is not left of the other divider, so it hides nothing. Hold ⌘ and drag it to the left, or use Reset positions."
                environment.log("the second divider is out of order and stays short")
            }
        }
        hidden.showCollapsed(length: length)
        stopCounting()
        environment.notice(notice)
        environment.log("hiding: divider \(Self.format(length)) pt long")
        environment.after(Self.iconCheckDelay) { [weak self] in
            self?.undoHidingIfTheIconIsGone()
        }
        return true
    }

    static let besideHousingNotice = "Cutter's icon is beside the camera housing, where it is easy to lose. Reset positions puts it back at the right end of the icons."

    /// Whether Cutter's icon is in view: on a display, and clear of a camera housing by
    /// a margin.
    private var iconIsInView: Bool {
        guard let icon = environment.anchorFrame(), icon.width > 0 else {
            return false
        }
        let screens = environment.screens()
        guard let screen = screens.first(where: { $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) }) else {
            return false
        }
        return !MenuBarCleanupGeometry.isClippedByNotch(
            itemMinX: icon.minX, notch: screen.notch, margin: MenuBarCleanupGeometry.notchMargin
        )
    }

    /// The last line of defence. Hiding must leave Cutter's icon where it is: the icon
    /// is the way back. Should macOS have moved it out of view with the rest all the
    /// same, everything is shown again and stays shown, and Settings says so.
    private func undoHidingIfTheIconIsGone() {
        guard state == .collapsed else {
            return
        }
        logGeometry("while hiding")
        guard !iconIsInView else {
            return
        }
        hidden?.showExpanded()
        alwaysHidden?.showExpanded()
        stopCounting()
        environment.notice("Hiding the icons took Cutter's own icon out of view or beside the camera housing, so it was undone. Nothing is hidden. Try Reset positions, or switch this off.")
        environment.log("hiding undone: Cutter's icon was no longer in view")
    }

    /// At launch the dividers have no place on screen for a moment. This waits for it,
    /// a few times over, and then hides: everything left of the divider, or only what
    /// is left of the always-hidden one when the rest is to stay shown at launch.
    private func hideOnceLaidOut(triesLeft: Int, everything: Bool) {
        environment.after(0.5) { [weak self] in
            guard let self, let hidden = self.hidden, self.state != .collapsed else {
                return
            }
            guard self.order(of: hidden) != .unknown else {
                if triesLeft > 1 {
                    self.hideOnceLaidOut(triesLeft: triesLeft - 1, everything: everything)
                } else {
                    self.environment.log("not hiding at launch: macOS has not laid the divider out")
                }
                return
            }
            self.logGeometry("at launch")
            if everything {
                self.collapse()
            } else if let alwaysHidden = self.alwaysHidden, self.order(of: alwaysHidden) == .leftOfIcon, self.isLeft(alwaysHidden, of: hidden) {
                alwaysHidden.showCollapsed(length: self.collapsedLength)
                self.environment.log("showing the hidden icons at launch; the always-hidden ones are hidden")
            }
        }
    }

    // MARK: - Order

    private enum Order {
        case leftOfIcon, rightOfIcon, unknown
    }

    private func order(of divider: MenuBarDividerItem) -> Order {
        guard let dividerFrame = divider.frame, let anchor = environment.anchorFrame(),
              dividerFrame.width > 0, anchor.width > 0
        else {
            return .unknown
        }
        let screens = environment.screens().map(\.frame)
        let isLeft = MenuBarCleanupGeometry.dividerIsLeftOfAnchor(
            divider: dividerFrame.offsetBy(dx: -Self.orderTolerance, dy: 0),
            onScreen: MenuBarCleanupGeometry.screen(holding: dividerFrame, among: screens),
            anchor: anchor, onScreen: MenuBarCleanupGeometry.screen(holding: anchor, among: screens)
        )
        return isLeft ? .leftOfIcon : .rightOfIcon
    }

    private func isLeft(_ divider: MenuBarDividerItem, of other: MenuBarDividerItem) -> Bool {
        guard let frame = divider.frame, let otherFrame = other.frame else {
            return false
        }
        let screens = environment.screens().map(\.frame)
        return MenuBarCleanupGeometry.dividerIsLeftOfAnchor(
            divider: frame, onScreen: MenuBarCleanupGeometry.screen(holding: frame, among: screens),
            anchor: otherFrame, onScreen: MenuBarCleanupGeometry.screen(holding: otherFrame, among: screens)
        )
    }

    // MARK: - The other apps' hidden icons

    /// Which of the other apps' items are out of sight, nearest the divider first:
    /// the ones left of the divider, and the ones right of it that are under a
    /// camera housing. Empty while macOS has not said where the divider is.
    func hiddenExtras(among all: [OtherMenuBarItem]) -> [OtherMenuBarItem] {
        guard let dividerMinX = hidden?.frame?.minX else {
            return []
        }
        let alwaysMinX = alwaysHidden?.frame?.minX
        let screens = environment.screens()
        return all.compactMap { extra -> OtherMenuBarItem? in
            var extra = extra
            if MenuBarCleanupGeometry.itemIsHidden(itemMaxX: extra.frame.maxX, dividerMinX: dividerMinX) {
                let isBeyondBoth = alwaysMinX.map { MenuBarCleanupGeometry.itemIsHidden(itemMaxX: extra.frame.maxX, dividerMinX: $0) } ?? false
                extra.section = isBeyondBoth ? .alwaysHidden : .hidden
            } else if let screen = screens.first(where: { $0.frame.contains(CGPoint(x: extra.frame.midX, y: extra.frame.midY)) }),
                      MenuBarCleanupGeometry.isClippedByNotch(itemMinX: extra.frame.minX, notch: screen.notch) {
                extra.section = .behindHousing
            } else {
                return nil
            }
            return extra
        }
        .sorted { $0.frame.maxX > $1.frame.maxX }
    }

    /// Opens a hidden item, as a click on it in the menu bar would.
    ///
    /// An item that is pushed off the screen opens its menu off the screen too. So the
    /// hidden icons are shown in the menu bar first, the item is waited for until
    /// macOS has it back on a display, and then it is pressed. The icons hide again
    /// by the usual count, which stands still while the item's menu is open. An item
    /// that takes no press has its app brought forward instead.
    func open(_ extra: OtherMenuBarItem) {
        guard state != .off, !isPressing else {
            return
        }
        switch extra.section {
        case .behindHousing:
            break
        case .hidden:
            if state == .collapsed {
                expand(everything: false)
            }
        case .alwaysHidden:
            expand(everything: true)
        }
        isPressing = true
        environment.log("opening a hidden item")
        pressOnceShown(extra, triesLeft: 30)
    }

    private func pressOnceShown(_ extra: OtherMenuBarItem, triesLeft: Int) {
        let isShown = environment.extraFrame(extra).map { frame in
            environment.screens().contains { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        } ?? false
        guard isShown || triesLeft == 0 else {
            environment.after(0.05) { [weak self] in
                self?.pressOnceShown(extra, triesLeft: triesLeft - 1)
            }
            return
        }
        // One more moment: the item says where it is a little before it is drawn there.
        environment.after(0.05) { [weak self] in
            guard let self else {
                return
            }
            self.environment.press(extra) { [weak self] pressed in
                guard let self else {
                    return
                }
                self.isPressing = false
                self.rehide.reset()
                if pressed {
                    self.environment.log("the item took the press")
                } else {
                    self.environment.bringForward(extra.pid)
                    self.environment.log("the item took no press; its app was brought forward")
                }
            }
        }
    }

    // MARK: - Displays

    /// A display was added, taken away or changed. A divider that is hiding gets the
    /// length that fits the displays there are now. One that shows is left alone, so
    /// what is shown stays as it was.
    func screensChanged() {
        let length = collapsedLength
        var changed = false
        for divider in [hidden, alwaysHidden].compactMap({ $0 }) where isCollapsed(divider) && divider.length != length {
            divider.showCollapsed(length: length)
            changed = true
        }
        if changed {
            let widths = environment.screens().map { Self.format($0.frame.width) }.joined(separator: ", ")
            environment.log("displays changed: hiding divider now \(Self.format(length)) pt long, for displays \(widths) pt wide")
        }
    }

    // MARK: - Hiding again by itself

    private func startCounting() {
        rehide.reset()
        guard stopTicking == nil, configuration.autoRehideDelay.seconds != nil else {
            return
        }
        stopTicking = environment.everySecond { [weak self] in
            self?.tick()
        }
    }

    private func stopCounting() {
        stopTicking?()
        stopTicking = nil
        rehide.reset()
    }

    /// Whether the shown icons are in use: Cutter's menu or its settings are open, or
    /// the pointer is in the menu bar of a display.
    var isHeld: Bool {
        if isMenuOpen || isPressing || environment.isSettingsOpen() || environment.isDropdownOpen() {
            return true
        }
        let pointer = environment.pointer()
        return environment.screens().contains { $0.hasInMenuBar(pointer) }
    }

    /// A second has passed with icons shown.
    func tick() {
        guard state == .expanded || state == .expandedAll else {
            stopCounting()
            return
        }
        if rehide.tick(delay: configuration.autoRehideDelay, isHeld: isHeld) {
            if !collapse() {
                // It cannot hide now; counting on would only say so every second.
                stopCounting()
            }
        }
    }

    // MARK: - Showing on resting and on scrolling

    private func updateWatching() {
        stopWatching?()
        stopWatching = nil
        guard hidden != nil, configuration.revealOnHover || configuration.revealOnScroll else {
            return
        }
        stopWatching = environment.watch(
            configuration.revealOnHover,
            configuration.revealOnScroll,
            { [weak self] in self?.pointerMoved() },
            { [weak self] down in self?.scrolled(down: down) }
        )
    }

    private var pointerIsOverTheIcons: Bool {
        let pointer = environment.pointer()
        return environment.screens().contains { $0.hasInIconHalfOfMenuBar(pointer) }
    }

    /// The pointer moved. If it is over the icons' half of a menu bar and still there
    /// a moment later, the hidden icons show.
    func pointerMoved() {
        guard configuration.revealOnHover, state == .collapsed, !isWaitingForDwell, pointerIsOverTheIcons else {
            return
        }
        isWaitingForDwell = true
        environment.after(Self.hoverDwell) { [weak self] in
            guard let self else {
                return
            }
            self.isWaitingForDwell = false
            if self.configuration.revealOnHover, self.state == .collapsed, self.pointerIsOverTheIcons {
                self.expand(everything: false)
            }
        }
    }

    /// A scroll over the icons' half of a menu bar: down shows the hidden icons, up
    /// hides them.
    func scrolled(down: Bool) {
        guard configuration.revealOnScroll, pointerIsOverTheIcons else {
            return
        }
        if down, state == .collapsed {
            expand(everything: false)
        } else if !down, state == .expanded || state == .expandedAll {
            collapse()
        }
    }

    // MARK: - The log

    /// Where Cutter's own items are, for the log. Numbers only, and only Cutter's.
    func logGeometry(_ moment: String) {
        func describe(_ frame: CGRect?) -> String {
            guard let frame else {
                return "not laid out"
            }
            return "x \(Self.format(frame.minX)) to \(Self.format(frame.maxX))"
        }
        var line = "\(moment): icon \(describe(environment.anchorFrame())); divider \(describe(hidden?.frame))"
        if let alwaysHidden {
            line += "; second divider \(describe(alwaysHidden.frame))"
        }
        if let hidden {
            switch order(of: hidden) {
            case .leftOfIcon: line += "; divider left of the icon"
            case .rightOfIcon: line += "; divider right of the icon"
            case .unknown: line += "; order not known"
            }
        }
        let screens = environment.screens()
        line += "; hiding length \(Self.format(collapsedLength)) pt for displays \(screens.map { Self.format($0.frame.width) }.joined(separator: ", ")) pt wide"
        if dividerIsUnderAHousing {
            line += "; divider under a camera housing"
        }
        let saved = MenuBarItem.allCases.map { item in
            environment.defaults.position(of: item).map { Self.format(CGFloat($0)) } ?? "none"
        }
        line += "; saved places (icon, divider, second): \(saved.joined(separator: ", "))"
        environment.log(line)
    }

    private static func format(_ value: CGFloat) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    // MARK: - The real world

    static func currentScreens() -> [MenuBarScreen] {
        NSScreen.screens.map { screen in
            MenuBarScreen(
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeAreaTop: screen.safeAreaInsets.top,
                topLeftArea: screen.auxiliaryTopLeftArea,
                topRightArea: screen.auxiliaryTopRightArea
            )
        }
    }

    /// Watches pointer moves and scrolls in every app, and in Cutter itself. macOS
    /// hands these to any app without a permission; keys are not among them.
    static func watchPointer(
        moves: Bool,
        scrolls: Bool,
        moved: @escaping () -> Void,
        scrolled: @escaping (_ down: Bool) -> Void
    ) -> () -> Void {
        var mask: NSEvent.EventTypeMask = []
        if moves {
            mask.insert(.mouseMoved)
        }
        if scrolls {
            mask.insert(.scrollWheel)
        }
        let handle: (NSEvent) -> Void = { event in
            if event.type == .scrollWheel {
                guard let down = scrollIsDown(deltaY: event.scrollingDeltaY, isInverted: event.isDirectionInvertedFromDevice) else {
                    return
                }
                scrolled(down)
            } else {
                moved()
            }
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handle)
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            handle(event)
            return event
        }
        return {
            [global, local].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        }
    }

    /// Which way the fingers, or the wheel, went: down or up, whichever way macOS is
    /// set to scroll. Nil for a scroll that went neither way.
    static func scrollIsDown(deltaY: CGFloat, isInverted: Bool) -> Bool? {
        guard deltaY != 0 else {
            return nil
        }
        return isInverted ? deltaY > 0 : deltaY < 0
    }
}

/// A divider as a status item in the real menu bar.
final class StatusItemDivider: MenuBarDividerItem {
    private let statusItem: NSStatusItem
    private let item: MenuBarItem

    init(item: MenuBarItem, defaults: MenuBarItemDefaults = UserDefaults.standard) {
        self.item = item
        defaults.prepare(item)
        statusItem = NSStatusBar.system.statusItem(withLength: MenuBarCleanupController.expandedLength)
        // Its own name, so that macOS keeps its place apart from Cutter's other items.
        statusItem.autosaveName = item.autosaveName
        // Always in the menu bar: a divider that is not there cannot be dragged back.
        statusItem.isVisible = true
        statusItem.behavior = []
        statusItem.button?.setAccessibilityLabel(
            item == .alwaysHiddenDivider ? "Cutter divider for icons that stay hidden" : "Cutter divider for hidden icons"
        )
    }

    var length: CGFloat {
        statusItem.length
    }

    var frame: CGRect? {
        statusItem.button?.window?.frame
    }

    func showExpanded() {
        statusItem.length = MenuBarCleanupController.expandedLength
        guard let button = statusItem.button else {
            return
        }
        button.title = ""
        button.image = MenuBarDividerGlyph.image(for: item)
        button.isEnabled = true
        button.appearsDisabled = false
        button.alphaValue = 1
    }

    func showCollapsed(length: CGFloat) {
        // Nothing to draw and nothing to click, before it grows: on macOS 26 the menu
        // bar would otherwise draw a highlight along the whole length and take the
        // clicks meant for what is behind it.
        if let button = statusItem.button {
            button.title = ""
            button.image = nil
            button.isEnabled = false
            button.appearsDisabled = true
            button.isHighlighted = false
            button.alphaValue = 0
        }
        statusItem.length = length
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }
}

/// The mark a divider shows while the icons left of it show: a thin upright line, in
/// short dashes for the always-hidden divider. A template image, so macOS colours it
/// for a light or a dark menu bar. Quiet on purpose: it is a divider, not an icon.
enum MenuBarDividerGlyph {
    static let size = CGSize(width: MenuBarCleanupController.expandedLength, height: 14)
    /// The line: one point wide in the middle, on whole pixels with one pixel to the
    /// point and with two.
    static let line = CGRect(x: 4, y: 2, width: 1, height: 10)
    static let opacity: CGFloat = 0.55

    /// The pieces of the line, bottom to top.
    static func segments(for item: MenuBarItem) -> [CGRect] {
        guard item == .alwaysHiddenDivider else {
            return [line]
        }
        return [0, 4, 8].map { CGRect(x: line.minX, y: line.minY + $0, width: line.width, height: 2) }
    }

    static func image(for item: MenuBarItem) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.withAlphaComponent(opacity).setFill()
            for segment in segments(for: item) {
                NSBezierPath(roundedRect: segment, xRadius: 0.5, yRadius: 0.5).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
