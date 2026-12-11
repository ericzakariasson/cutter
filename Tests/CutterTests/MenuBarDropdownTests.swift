import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

/// Made-up menu bar items. No test reads a menu bar: what the list shows is put in by hand.
private func item(
    _ id: String, title: String? = nil, detail: String? = nil, badge: String? = nil, section: OtherMenuBarItem.Section = .hidden
) -> OtherMenuBarItem {
    OtherMenuBarItem(
        id: id, pid: 100, title: title ?? "Sample \(id)", detail: detail, badge: badge, icon: nil,
        frame: CGRect(x: -100, y: 0, width: 24, height: 22), section: section
    )
}

/// A made-up height for what a list holds: so much for each state, and so much a row.
/// The tests of the panel use it, so that they do not depend on a font.
private func madeUpHeight(_ model: MenuBarDropdownModel) -> CGFloat {
    switch model.state {
    case .loading: return 90
    case .needsAccess: return 150
    case .loaded: return model.items.isEmpty ? 120 : 60 + 40 * CGFloat(model.items.count)
    }
}

/// What the list's model did, recorded.
private final class Desk {
    var isAllowed = true
    var found: [OtherMenuBarItem] = []
    /// Scans asked for and not answered yet.
    var scans: [(MenuBarScan) -> Void] = []
    var answersAtOnce = true
    var isShown = false
    var events: [String] = []
    /// How many times the model said the icons had been read.
    var listed = 0
    var log: [String] = []

    func model() -> MenuBarDropdownModel {
        var environment = MenuBarDropdownModel.Environment()
        environment.isAllowed = { [unowned self] in isAllowed }
        environment.scan = { [unowned self] answer in
            if answersAtOnce {
                answer(MenuBarScan(items: found))
            } else {
                scans.append(answer)
            }
        }
        // As the app does it: only what is hidden is listed.
        environment.hidden = { $0.items.filter { !$0.id.hasPrefix("shown") } }
        environment.isShownInMenuBar = { [unowned self] in isShown }
        environment.open = { [unowned self] in events.append("open \($0.id)") }
        environment.toggleInMenuBar = { [unowned self] in events.append("toggle") }
        environment.close = { [unowned self] in events.append("close") }
        environment.closeAtOnce = { [unowned self] in events.append("close at once") }
        environment.listed = { [unowned self] in listed += 1 }
        environment.log = { [unowned self] in log.append($0) }
        return MenuBarDropdownModel(environment: environment)
    }
}

/// The frames and deadlines of the list's coming and going, moved by hand. No test
/// waits for a display or a clock.
private final class Frames {
    var time: TimeInterval = 100
    /// Every frame callback ever handed out, stopped ones too.
    var all: [(TimeInterval) -> Void] = []
    private var running: [Int: (TimeInterval) -> Void] = [:]
    private var deadlines: [(at: TimeInterval, work: () -> Void)] = []
    var isRunning: Bool { !running.isEmpty }
    var runningCount: Int { running.count }
    /// When off, no frame arrives, as if the display had none to give.
    var delivers = true

    func drive(_ controller: MenuBarDropdownController) {
        controller.everyFrame = { frame in
            let id = self.all.count
            self.all.append(frame)
            self.running[id] = frame
            return { self.running[id] = nil }
        }
        controller.after = { delay, work in
            self.deadlines.append((self.time + delay, work))
        }
    }

    /// Lets time pass, a frame at a time.
    func pass(_ seconds: TimeInterval) {
        let end = time + seconds
        while time < end - 0.000_001 {
            time = min(time + 1.0 / 120, end)
            if delivers {
                for id in running.keys.sorted() {
                    running[id]?(time)
                }
            }
            let due = deadlines.filter { $0.at <= time }
            deadlines.removeAll { $0.at <= time }
            due.forEach { $0.work() }
        }
    }
}

private func keyDown(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode
    )!
}

@MainActor
@Suite struct MenuBarDropdownModelTests {
    @Test func openingListsTheHiddenIconsAndSelectsTheFirst() {
        let desk = Desk()
        desk.found = [item("timer"), item("shown one"), item("weather")]
        let model = desk.model()

        model.reload()

        #expect(model.state == .loaded)
        #expect(model.items.map(\.id) == ["timer", "weather"])
        #expect(model.selection == 0)
    }

    /// Reading the other apps' icons takes a moment. Until the answer is there the
    /// list says so, and it shows nothing left over from before.
    @Test func untilTheIconsAreReadTheListSaysSo() {
        let desk = Desk()
        desk.answersAtOnce = false
        let model = desk.model()

        model.reload()
        #expect(model.state == .loading)
        #expect(model.items.isEmpty)

        desk.scans[0](MenuBarScan(items: [item("timer")]))
        #expect(model.state == .loaded)
        #expect(model.items.count == 1)
    }

    /// An answer that comes after the list was closed, or opened again, is dropped.
    /// The model says when the icons have been read, which is when the list's height
    /// changes: once for each answer it takes, and not for one it drops.
    @Test func theModelSaysWhenTheIconsHaveBeenRead() {
        let desk = Desk()
        desk.found = [item("a")]
        desk.answersAtOnce = false
        let model = desk.model()
        model.reload()
        #expect(desk.listed == 0)
        desk.scans[0](MenuBarScan(items: desk.found))
        #expect(desk.listed == 1)

        // Asked again before the answer: the first answer is dropped, unannounced.
        model.reload()
        model.reload()
        desk.scans[1](MenuBarScan(items: desk.found))
        #expect(desk.listed == 1)
        desk.scans[2](MenuBarScan(items: desk.found))
        #expect(desk.listed == 2)

        // Closed before the answer: dropped as well.
        model.reload()
        model.forget()
        desk.scans[3](MenuBarScan(items: desk.found))
        #expect(desk.listed == 2)

        // Without access nothing is read, and nothing is announced.
        desk.isAllowed = false
        model.reload()
        #expect(desk.listed == 2)
        #expect(desk.scans.count == 4)
    }

    @Test func aLateAnswerIsDropped() {
        let desk = Desk()
        desk.answersAtOnce = false
        let model = desk.model()
        model.reload()
        model.forget()
        desk.scans[0](MenuBarScan(items: [item("timer")]))
        #expect(model.items.isEmpty)

        model.reload()
        model.reload()
        desk.scans[1](MenuBarScan(items: [item("old")]))
        #expect(model.items.isEmpty)
        desk.scans[2](MenuBarScan(items: [item("new")]))
        #expect(model.items.map(\.id) == ["new"])
    }

    @Test func withoutAccessibilityAccessTheListSaysWhatItNeedsAndReadsNothing() {
        let desk = Desk()
        desk.isAllowed = false
        desk.answersAtOnce = false
        let model = desk.model()

        model.reload()

        #expect(model.state == .needsAccess)
        #expect(desk.scans.isEmpty)
        // Showing the icons in the menu bar needs no access and is still offered.
        model.perform(.toggleInMenuBar)
        #expect(desk.events == ["close at once", "toggle"])
    }

    @Test func nothingHiddenIsAStateOfItsOwn() {
        let desk = Desk()
        desk.found = [item("shown one")]
        let model = desk.model()
        model.reload()
        #expect(model.state == .loaded)
        #expect(model.items.isEmpty)
        #expect(model.selection == nil)
        // The keys do nothing with nothing listed.
        model.perform(.move(1))
        model.perform(.open)
        #expect(model.selection == nil)
        #expect(desk.events.isEmpty)
    }

    @Test func closingLetsGoOfWhatWasListed() {
        let desk = Desk()
        desk.found = [item("timer")]
        let model = desk.model()
        model.reload()
        model.forget()
        #expect(model.items.isEmpty)
        #expect(model.selection == nil)
    }

    @Test func theArrowsMoveThroughTheListAndStopAtItsEnds() {
        let desk = Desk()
        desk.found = [item("a"), item("b"), item("c")]
        let model = desk.model()
        model.reload()

        model.perform(.move(1))
        model.perform(.move(1))
        #expect(model.selection == 2)
        model.perform(.move(1))
        #expect(model.selection == 2)
        model.perform(.move(-1))
        model.perform(.move(-1))
        model.perform(.move(-1))
        #expect(model.selection == 0)
        // With nothing selected, down begins at the top and up at the bottom.
        model.selection = nil
        model.perform(.move(1))
        #expect(model.selection == 0)
        model.selection = nil
        model.perform(.move(-1))
        #expect(model.selection == 2)
    }

    /// Opening an item closes the list first: the item's own menu is what comes next.
    @Test func returnOpensTheSelectedItemAfterClosingTheList() {
        let desk = Desk()
        desk.found = [item("a"), item("b")]
        let model = desk.model()
        model.reload()
        model.perform(.move(1))

        model.perform(.open)
        #expect(desk.events == ["close at once", "open b"])

        model.open(model.items[0])
        #expect(desk.events == ["close at once", "open b", "close at once", "open a"])
    }

    @Test func theButtonSaysWhatItWillDoToTheMenuBar() {
        let desk = Desk()
        let model = desk.model()
        model.reload()
        #expect(model.toggleTitle == "Show in menu bar")
        #expect(!model.isShownInMenuBar)

        desk.isShown = true
        model.reload()
        #expect(model.toggleTitle == "Hide in menu bar")

        model.perform(.toggleInMenuBar)
        #expect(desk.events == ["close at once", "toggle"])
    }

    /// The log gets how many items were listed, and nothing about them.
    @Test func theLogHasACountOnly() {
        let desk = Desk()
        desk.found = [item("private", title: "Private title", detail: "Private app"), item("other")]
        let model = desk.model()
        model.reload()
        #expect(desk.log == ["2 hidden item(s) listed"])
    }

    @Test func theKeysOfTheList() {
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.downArrow)) == .move(1))
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.upArrow)) == .move(-1))
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.returnKey)) == .open)
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.keypadEnter)) == .open)
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.space)) == .toggleInMenuBar)
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.escape)) == .close)
        // With a modifier the keys are someone else's, the global shortcuts' for one.
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.returnKey, [.control, .command])) == nil)
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.downArrow, [.command])) == nil)
        #expect(MenuBarDropdownModel.command(for: keyDown(KeyCode.tab)) == nil)
    }
}

/// The panel is made here and never shown, and listens to nothing on this Mac.
@MainActor
@Suite struct MenuBarDropdownControllerTests {
    private let screens = [
        MenuBarScreen(
            frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
            safeAreaTop: 32,
            topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
            topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
        ),
        MenuBarScreen(
            frame: CGRect(x: -400, y: 1000, width: 3000, height: 1300),
            visibleFrame: CGRect(x: -400, y: 1000, width: 3000, height: 1270)
        ),
    ]

    private func controller(_ desk: Desk, _ frames: Frames = Frames()) -> MenuBarDropdownController {
        let controller = MenuBarDropdownController(model: desk.model())
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        controller.screens = { screens }
        controller.anchorFrame = { CGRect(x: 1200, y: 967, width: 36, height: 33) }
        controller.pointer = { CGPoint(x: 1218, y: 980) }
        controller.reduceMotion = { false }
        controller.naturalHeight = madeUpHeight
        frames.drive(controller)
        return controller
    }

    /// The sheet hangs just under the menu bar, centred under the icon. The window is
    /// larger than the sheet by a clear margin all round, so its top lies over the bar.
    @Test func theListHangsCentredJustUnderTheIcon() {
        let icon = CGRect(x: 1200, y: 967, width: 36, height: 33)
        let origin = MenuBarDropdownController.origin(
            forPanelOfSize: CGSize(width: 372, height: 388), margin: 36, under: icon, on: screens
        )
        // The sheet is 300 by 316: centred on the icon's middle, its top 4 pt under the bar.
        #expect(origin.x + 36 + 150 == icon.midX)
        #expect(origin.y + 36 + 316 == 967 - MenuBarDropdownController.gap)
        // The window itself reaches up over the menu bar by its margin, less the gap.
        #expect(origin.y + 388 == 967 - MenuBarDropdownController.gap + 36)
        #expect(origin.y + 388 > 967)
    }

    /// Near the edge of a display the sheet stays on it.
    @Test func theListStaysOnTheIconsDisplay() {
        let size = CGSize(width: 372, height: 388)
        // An icon near the right edge: the sheet stops 8 pt short of the edge.
        let right = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: 1540, y: 967, width: 36, height: 33), on: screens)
        #expect(right.x + 36 + 300 == 1592)
        // An icon near the left edge.
        let left = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: 40, y: 967, width: 36, height: 33), on: screens)
        #expect(left.x + 36 == 8)
    }

    /// On another display the list hangs under that display's menu bar, by that bar's
    /// own height, and is kept within that display, which here begins left of zero
    /// and stands above the first.
    @Test func onAnotherDisplayTheListHangsUnderThatDisplaysMenuBar() {
        let size = CGSize(width: 372, height: 388)
        let wide = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: 2000, y: 2270, width: 36, height: 30), on: screens)
        #expect(wide.x + 36 + 150 == 2018)
        #expect(wide.y + 36 + 316 == 2270 - MenuBarDropdownController.gap)
        // Near that display's right edge, which is not the first display's.
        let edge = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: 2560, y: 2270, width: 36, height: 30), on: screens)
        #expect(edge.x + 36 + 300 == 2592)
        // And near its left edge, left of zero.
        let far = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: -390, y: 2270, width: 36, height: 30), on: screens)
        #expect(far.x + 36 == -392)
        // An anchor that sits higher than the bar's lower edge still leaves the bar free.
        let high = MenuBarDropdownController.origin(forPanelOfSize: size, margin: 36, under: CGRect(x: 1200, y: 990, width: 36, height: 10), on: screens)
        #expect(high.y + 36 + 316 == 967 - MenuBarDropdownController.gap)
    }

    /// The list's panel stays where it is put. AppKit pushes an ordinary panel down
    /// until none of it is under the menu bar, which left the sheet hanging a
    /// margin's height below the bar.
    @Test func thePanelIsNotPushedDownFromUnderTheMenuBar() throws {
        let panel = controller(Desk()).makePanel()
        #expect(panel is MenuBarDropdownPanel)
        let screen = try #require(NSScreen.screens.first)
        // Its top a point under the top of the display: over the menu bar.
        let wanted = NSRect(x: screen.frame.midX, y: screen.frame.maxY - panel.frame.height - 1, width: panel.frame.width, height: panel.frame.height)
        #expect(panel.constrainFrameRect(wanted, to: screen) == wanted)
        panel.setFrameOrigin(wanted.origin)
        #expect(panel.frame.origin == wanted.origin)
    }

    /// It is otherwise the panel the other panels use: the same surface, the same
    /// keys, the same way of closing.
    @Test func thePanelKeepsWhatTheSharedPanelHas() {
        let desk = Desk()
        desk.found = [item("a"), item("b")]
        let frames = Frames()
        let controller = controller(desk, frames)
        let panel = controller.makePanel()
        #expect(panel.contentView is ScreenshotPanelSurface)
        #expect(panel.delegate === controller)
        #expect(panel.level == .floating)
        #expect(!panel.isOpaque)
        #expect(!panel.isReleasedWhenClosed)
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        // Its keys reach the list, and Escape closes it.
        controller.toggle()
        #expect(panel.onKeyDown?(keyDown(KeyCode.downArrow)) == true)
        #expect(controller.model.selection == 1)
        panel.onCancel?()
        frames.pass(0.2)
        #expect(!controller.isOpen)
    }

    @Test func aClickOnTheIconOpensTheListAndAnotherClosesIt() {
        let desk = Desk()
        desk.found = [item("timer")]
        let frames = Frames()
        let controller = controller(desk, frames)

        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.model.items.count == 1)

        controller.toggle()
        frames.pass(0.2)
        #expect(!controller.isOpen)
        // What was listed is let go of when the list closes.
        #expect(controller.model.items.isEmpty)
    }

    /// A click on Cutter's icon while the list is open reaches Cutter twice: as a click
    /// outside the list, which closes it, and as a click on the icon. The second must
    /// not open it again.
    @Test func theClickThatClosedTheListDoesNotOpenItAgain() {
        let desk = Desk()
        let frames = Frames()
        let controller = controller(desk, frames)
        var time = Date(timeIntervalSinceReferenceDate: 1_000)
        controller.now = { time }
        controller.toggle()
        frames.pass(0.4)

        // The click arrives as the icon's while the list is still on its way out.
        controller.close(.clickElsewhere)
        time += 0.05
        frames.pass(0.05)
        controller.toggle()
        #expect(controller.phase == .leaving)
        frames.pass(0.2)
        #expect(!controller.isOpen)

        // The next click, a moment later, opens it as usual.
        time += 0.2
        controller.toggle()
        #expect(controller.isOpen)
        frames.pass(0.4)

        // Or the click arrives as the icon's when the list has already gone.
        controller.close(.lostKeyboard)
        frames.pass(0.2)
        time += 0.2
        #expect(!controller.isOpen)
        controller.toggle()
        #expect(!controller.isOpen)
        time += 1
        controller.toggle()
        #expect(controller.isOpen)
        frames.pass(0.4)

        // Closed with Escape, the next click opens it at once.
        controller.close(.command)
        frames.pass(0.2)
        time += 0.2
        #expect(!controller.isOpen)
        controller.toggle()
        #expect(controller.isOpen)
    }

    @Test func choosingAnItemClosesTheList() {
        let desk = Desk()
        desk.found = [item("timer")]
        let controller = controller(desk)
        var opened: [String] = []
        controller.model.environment.open = { opened.append($0.id) }
        controller.toggle()

        #expect(controller.handleKey(keyDown(KeyCode.returnKey)))

        #expect(!controller.isOpen)
        #expect(opened == ["timer"])
    }

    @Test func theListUsesItsOwnKeysAndLeavesTheRest() {
        let desk = Desk()
        desk.found = [item("a"), item("b")]
        let frames = Frames()
        let controller = controller(desk, frames)
        controller.toggle()
        #expect(controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(controller.model.selection == 1)
        #expect(!controller.handleKey(keyDown(KeyCode.tab)))
        #expect(!controller.handleKey(keyDown(KeyCode.s, [.control, .command])))
        #expect(controller.handleKey(keyDown(KeyCode.escape)))
        frames.pass(0.2)
        #expect(!controller.isOpen)
    }

    /// The panel has the size of the list, as high as what is in it, plus the clear
    /// margin around the sheet. The system is told not to animate it, as with
    /// Cutter's other panels: the list's coming and going is Cutter's own, and the
    /// only one.
    @Test func thePanelIsCompactAndTheSystemDoesNotAnimateIt() {
        let panel = controller(Desk()).makePanel()
        #expect(panel.animationBehavior == .none)
        // Clear until it is asked for.
        #expect(panel.alphaValue == 0)
        // Nothing has been read yet: it is as high as the words that say so.
        #expect(panel.frame.size == CGSize(
            width: MenuBarDropdownView.width + 2 * ScreenshotPanelSurface.margin,
            height: 90 + 2 * ScreenshotPanelSurface.margin
        ))
        #expect(MenuBarDropdownView.width <= 320)
        #expect(MenuBarDropdownView.maximumHeight >= 380)
        #expect(MenuBarDropdownView.maximumHeight <= 420)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
    }
}

/// How the list comes and goes. Time is moved by hand, and no panel is on screen.
@MainActor
@Suite struct MenuBarDropdownMotionControllerTests {
    private typealias Motion = MenuBarDropdownMotion

    private let screens = [
        MenuBarScreen(
            frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
            safeAreaTop: 32,
            topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
            topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
        ),
    ]

    /// A list with one made-up item, its closings recorded.
    private final class Stage {
        let desk = Desk()
        let frames = Frames()
        let controller: MenuBarDropdownController
        var closings: [KeyboardPanelController.CloseReason] = []
        var opened: [String] = []
        var reduceMotion = false
        var icon = CGRect(x: 1200, y: 967, width: 36, height: 33)

        init(screens: [MenuBarScreen]) {
            desk.found = [item("timer"), item("notes")]
            controller = MenuBarDropdownController(model: desk.model())
            controller.listensToTheSystem = false
            controller.putsThePanelOnScreen = false
            controller.screens = { screens }
            controller.anchorFrame = { [unowned self] in icon }
            controller.pointer = { [unowned self] in CGPoint(x: icon.midX, y: icon.midY) }
            controller.reduceMotion = { [unowned self] in reduceMotion }
            controller.naturalHeight = madeUpHeight
            frames.drive(controller)
            let forget = controller.onClose
            controller.onClose = { [unowned self] reason in
                closings.append(reason)
                forget?(reason)
            }
            controller.model.environment.open = { [unowned self] in
                // By now the list is closed: nothing of it is in the way of the press.
                opened.append("\($0.id) with the list \(controller.isOpen ? "open" : "closed")")
            }
        }
    }

    // MARK: - Coming in

    /// It comes in from small, high and clear, has the keyboard from the first
    /// moment, and settles as itself: fully there, its own size, in its place.
    @Test func openingComesInAndSettles() {
        let stage = Stage(screens: screens)
        let controller = stage.controller

        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.phase == .entering)
        #expect(controller.pose == Motion.enterStart(reduceMotion: false))
        #expect(stage.frames.runningCount == 1)

        stage.frames.pass(0.06)
        #expect(controller.phase == .entering)
        #expect(controller.pose.opacity > 0.5)
        #expect(controller.pose.scale > 0.92)
        #expect(controller.pose.scale < 1)
        #expect(controller.pose.lift > 0)

        stage.frames.pass(0.3)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.isOpen)
        // Settled, nothing runs on.
        #expect(!stage.frames.isRunning)
        stage.frames.pass(2)
        #expect(controller.phase == .shown)
        #expect(stage.closings.isEmpty)
    }

    /// The keys work while it is still coming in.
    @Test func theKeysWorkWhileItComesIn() {
        let stage = Stage(screens: screens)
        stage.controller.toggle()
        stage.frames.pass(0.03)
        #expect(stage.controller.phase == .entering)
        #expect(stage.controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(stage.controller.model.selection == 1)
    }

    // MARK: - Where it grows from

    @Test func itGrowsFromUnderTheIcon() {
        let stage = Stage(screens: screens)
        stage.controller.toggle()
        #expect(stage.controller.anchorX == MenuBarDropdownView.width / 2)
    }

    /// Near the edge of the display the sheet is kept on it, and the list grows from
    /// under the icon all the same, off the sheet's middle.
    @Test func nearTheEdgeOfTheDisplayItStillGrowsFromUnderTheIcon() {
        let stage = Stage(screens: screens)
        stage.icon = CGRect(x: 1540, y: 967, width: 36, height: 33)
        stage.controller.toggle()
        // The sheet reaches from 1292 to 1592; the icon's middle is at 1558.
        #expect(stage.controller.anchorX == 266)

        stage.controller.closeAtOnce(.command)
        stage.icon = CGRect(x: 4, y: 967, width: 36, height: 33)
        stage.controller.toggle()
        // The sheet begins at 8; the icon's middle, at 22, is over its rounded corner.
        #expect(stage.controller.anchorX == 26)
    }

    // MARK: - Going away

    /// Escape starts it going. It is still open, with the keyboard, until it has
    /// gone, a little over a tenth of a second later; then it closes, once.
    @Test func closingGoesAwayFirst() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.4)

        #expect(controller.handleKey(keyDown(KeyCode.escape)))
        #expect(controller.phase == .leaving)
        #expect(controller.isOpen)
        #expect(stage.closings.isEmpty)

        stage.frames.pass(0.06)
        #expect(controller.phase == .leaving)
        #expect(controller.pose.opacity < 1)
        #expect(controller.pose.scale < 1)
        #expect(controller.pose.lift > 0)

        stage.frames.pass(0.1)
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.closings == [.command])
        #expect(controller.model.items.isEmpty)
        // Its size and place are put back: nothing of the going is on it next time.
        #expect(controller.pose == Motion.shown)
        #expect(!stage.frames.isRunning)

        stage.frames.pass(2)
        #expect(stage.closings == [.command])
    }

    /// While it is going, more reasons to close change nothing, and its keys do nothing.
    @Test func whileItGoesNothingElseClosesItOrMovesInIt() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.4)

        controller.close(.clickElsewhere)
        stage.frames.pass(0.03)
        controller.close(.lostKeyboard)
        controller.close(.otherAppCameForward)
        controller.close(.command)
        #expect(stage.frames.runningCount == 1)
        // Its keys are taken and do nothing; other keys are left alone.
        #expect(controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(controller.model.selection == 0)
        #expect(controller.handleKey(keyDown(KeyCode.returnKey)))
        #expect(stage.opened.isEmpty)
        #expect(!controller.handleKey(keyDown(KeyCode.tab)))

        stage.frames.pass(0.2)
        #expect(stage.closings == [.clickElsewhere])
        #expect(!controller.isOpen)
    }

    /// Choosing an item closes the list this instant, with no going-away: the item
    /// is pressed in the menu bar next, and the list is not in the way of it.
    @Test func choosingAnItemClosesAtOnce() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.4)

        #expect(controller.handleKey(keyDown(KeyCode.returnKey)))
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.closings == [.command])
        #expect(stage.opened == ["timer with the list closed"])
        #expect(!stage.frames.isRunning)

        // Also while it is still coming in.
        controller.toggle()
        stage.frames.pass(0.05)
        #expect(controller.handleKey(keyDown(KeyCode.returnKey)))
        #expect(controller.phase == .hidden)
        #expect(stage.closings == [.command, .command])
        #expect(!stage.frames.isRunning)
        stage.frames.pass(2)
        #expect(controller.phase == .hidden)
        #expect(stage.closings.count == 2)
    }

    /// Showing the icons in the menu bar closes it at once too.
    @Test func showingTheIconsInTheMenuBarClosesAtOnce() {
        let stage = Stage(screens: screens)
        var toggled = 0
        stage.controller.model.environment.toggleInMenuBar = { toggled += 1 }
        stage.controller.toggle()
        stage.frames.pass(0.4)
        stage.controller.model.perform(.toggleInMenuBar)
        #expect(stage.controller.phase == .hidden)
        #expect(!stage.controller.isOpen)
        #expect(toggled == 1)
    }

    /// The Mac going to sleep closes it at once.
    @Test func sleepClosesAtOnce() {
        let stage = Stage(screens: screens)
        stage.controller.toggle()
        stage.frames.pass(0.4)
        stage.controller.close(.sleep)
        #expect(stage.controller.phase == .hidden)
        #expect(stage.closings == [.sleep])
    }

    // MARK: - Turning round

    /// Closed with Escape and asked for again before it has gone: it turns round
    /// from where it is and comes back. It never closed, and it does not close later.
    @Test func askedForWhileItGoesItComesBack() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.4)

        controller.close(.command)
        stage.frames.pass(0.05)
        let halfGone = controller.pose
        #expect(halfGone.opacity < 1)
        #expect(halfGone.opacity > 0)

        controller.toggle()
        #expect(controller.phase == .entering)
        #expect(controller.isOpen)
        // From where it was: nothing jumps.
        #expect(controller.pose == halfGone)
        #expect(stage.frames.runningCount == 1)

        stage.frames.pass(0.01)
        #expect(controller.pose.opacity > halfGone.opacity)

        stage.frames.pass(0.4)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.isOpen)
        // What was left of the going, its deadline included, does nothing now.
        stage.frames.pass(2)
        #expect(controller.isOpen)
        #expect(stage.closings.isEmpty)
        #expect(controller.model.items.count == 2)

        // And it closes as usual afterwards.
        controller.close(.command)
        stage.frames.pass(0.2)
        #expect(stage.closings == [.command])
    }

    /// The icon clicked again while the list is still coming in: it turns round from
    /// where it is and goes.
    @Test func clickedAgainWhileItComesInItGoes() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.04)
        let halfIn = controller.pose
        #expect(halfIn.opacity < 1)

        controller.toggle()
        #expect(controller.phase == .leaving)
        #expect(controller.pose == halfIn)
        #expect(controller.isOpen)
        #expect(stage.frames.runningCount == 1)

        stage.frames.pass(0.2)
        #expect(controller.phase == .hidden)
        #expect(stage.closings == [.toggledOff])
        // What was left of the coming in does not bring it back.
        stage.frames.pass(2)
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.closings.count == 1)
    }

    /// Clicked many times in a row, as fast as can be: one list, open or closed, and
    /// one motion at most at any moment.
    @Test func clickedOverAndOverItIsNeverTwiceOpenOrStuck() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        for click in 1...9 {
            controller.toggle()
            #expect(stage.frames.runningCount == 1)
            #expect(controller.isOpen)
            #expect(controller.phase == (click % 2 == 1 ? .entering : .leaving))
            stage.frames.pass(0.02)
        }
        // The ninth click asked for it: it is there, fully.
        stage.frames.pass(1)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.isOpen)
        #expect(stage.closings.isEmpty)
        #expect(!stage.frames.isRunning)

        // A tenth: it goes, and is gone.
        controller.toggle()
        stage.frames.pass(1)
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.closings == [.toggledOff])
        #expect(!stage.frames.isRunning)
    }

    /// Frames of a motion that has been stopped do nothing, however late they come.
    @Test func framesOfAnEarlierMotionDoNothing() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(0.4)
        controller.close(.command)
        stage.frames.pass(0.05)
        controller.toggle()
        stage.frames.pass(0.4)
        #expect(controller.phase == .shown)
        #expect(stage.frames.all.count == 3)

        // The coming in, the going, and the coming back: all three, far in the future.
        for frame in stage.frames.all {
            frame(stage.frames.time + 10)
        }
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.isOpen)
        #expect(stage.closings.isEmpty)

        // And after it has closed, they do not show it again.
        controller.closeAtOnce(.command)
        for frame in stage.frames.all {
            frame(stage.frames.time + 20)
        }
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
    }

    /// Should no frame ever come, the list still ends up where it was going: fully
    /// there with the keyboard, and not clear; or closed, and not left open.
    @Test func withoutASingleFrameItStillArrives() {
        let stage = Stage(screens: screens)
        let controller = stage.controller
        stage.frames.delivers = false

        controller.toggle()
        #expect(controller.pose.opacity == 0)
        stage.frames.pass(1)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)

        controller.close(.command)
        #expect(controller.isOpen)
        stage.frames.pass(1)
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.closings == [.command])
    }

    // MARK: - Reduce Motion

    /// With Reduce Motion on the list fades in and out, its own size and in its
    /// place throughout.
    @Test func withReduceMotionItOnlyFades() {
        let stage = Stage(screens: screens)
        stage.reduceMotion = true
        let controller = stage.controller

        controller.toggle()
        #expect(controller.pose == Motion.Pose(opacity: 0, scale: 1, lift: 0))
        var sawItHalfThere = false
        for _ in 0..<60 {
            stage.frames.pass(1.0 / 120)
            #expect(controller.pose.scale == 1)
            #expect(controller.pose.lift == 0)
            sawItHalfThere = sawItHalfThere || (controller.pose.opacity > 0 && controller.pose.opacity < 1)
        }
        #expect(sawItHalfThere)
        #expect(controller.phase == .shown)

        controller.close(.command)
        sawItHalfThere = false
        for _ in 0..<60 where controller.isOpen {
            stage.frames.pass(1.0 / 120)
            #expect(controller.pose.scale == 1)
            #expect(controller.pose.lift == 0)
            sawItHalfThere = sawItHalfThere || (controller.pose.opacity > 0 && controller.pose.opacity < 1)
        }
        #expect(sawItHalfThere)
        #expect(!controller.isOpen)
        #expect(stage.closings == [.command])
    }

    /// The setting is read each time the list starts to move.
    @Test func reduceMotionIsReadEachTime() {
        let stage = Stage(screens: screens)
        stage.controller.toggle()
        #expect(stage.controller.pose.scale < 1)
        stage.frames.pass(0.4)
        stage.controller.closeAtOnce(.command)

        stage.reduceMotion = true
        stage.controller.toggle()
        #expect(stage.controller.pose.scale == 1)
    }

    // MARK: - What a pose does to the panel

    /// A panel made and never shown: the pose fades the window, lifts the window,
    /// and sizes the sheet about the point under the icon. Settled, the window is
    /// fully there, in its place, and the sheet has no transform left on it.
    @Test func aPoseFadesAndLiftsTheWindowAndSizesTheSheet() throws {
        let stage = Stage(screens: screens)
        let panel = stage.controller.makePanel()
        let surface = try #require(panel.contentView as? ScreenshotPanelSurface)
        surface.layoutSubtreeIfNeeded()
        let layer = try #require(surface.sheet.layer)
        let resting = CGPoint(x: 400, y: 200)

        MenuBarDropdownController.draw(Motion.Pose(opacity: 0.4, scale: 0.92, lift: 8), on: panel, restingAt: resting, anchorX: 150)
        #expect(abs(panel.alphaValue - 0.4) < 0.001)
        #expect(panel.frame.origin == CGPoint(x: 400, y: 208))
        #expect(!CATransform3DIsIdentity(layer.transform))
        #expect(abs(layer.transform.m11 - 0.92) < 0.000_1)
        #expect(abs(layer.transform.m22 - 0.92) < 0.000_1)

        MenuBarDropdownController.draw(Motion.shown, on: panel, restingAt: resting, anchorX: 150)
        #expect(panel.alphaValue == 1)
        #expect(panel.frame.origin == resting)
        #expect(CATransform3DIsIdentity(layer.transform))
        // The window is no larger or smaller for any of it.
        #expect(panel.frame.size == CGSize(
            width: MenuBarDropdownView.width + 2 * ScreenshotPanelSurface.margin,
            height: 90 + 2 * ScreenshotPanelSurface.margin
        ))
    }

    /// The transform keeps the point under the icon where it is and brings the rest
    /// of the sheet towards it, wherever the layer happens to have its own anchor.
    @Test(arguments: [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1)])
    func theSheetIsSizedAboutThePointUnderTheIcon(_ anchorPoint: CGPoint) {
        let size = CGSize(width: 300, height: 316)
        let host = CALayer()
        host.bounds = CGRect(x: 0, y: 0, width: 372, height: 388)
        let layer = CALayer()
        layer.anchorPoint = anchorPoint
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.position = CGPoint(x: 36 + anchorPoint.x * size.width, y: 36 + anchorPoint.y * size.height)
        host.addSublayer(layer)

        // The point under the icon, on the top edge, right of the middle.
        let point = CGPoint(x: 266, y: 316)
        layer.transform = MenuBarDropdownController.transform(scale: 0.5, about: point, in: size, anchorPoint: anchorPoint)

        func onTheHost(_ p: CGPoint) -> CGPoint {
            layer.convert(p, to: host)
        }
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
            abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001
        }
        // The point itself has not moved.
        #expect(near(onTheHost(point), CGPoint(x: 36 + 266, y: 36 + 316)))
        // Every corner has come half-way towards it, as the plain sum says.
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0), CGPoint(x: 0, y: 316), CGPoint(x: 300, y: 316)] {
            let expected = Motion.scaled(corner, by: 0.5, about: point)
            #expect(near(onTheHost(corner), CGPoint(x: 36 + expected.x, y: 36 + expected.y)))
        }
        // Smaller than itself, about a point of its own, it is wholly within where it rests.
        let resting = CGRect(x: 36, y: 36, width: 300, height: 316)
        #expect(resting.contains(onTheHost(CGPoint(x: 0, y: 0))))
        #expect(resting.contains(onTheHost(CGPoint(x: 299.9, y: 315.9))))

        // At its own size there is no transform at all.
        #expect(CATransform3DIsIdentity(MenuBarDropdownController.transform(scale: 1, about: point, in: size, anchorPoint: anchorPoint)))
    }

    /// On the panel itself, the top edge of the sheet is what stays: the list grows
    /// downwards from the menu bar, whichever way up the sheet counts.
    @Test func onThePanelTheTopEdgeStays() throws {
        let stage = Stage(screens: screens)
        let panel = stage.controller.makePanel()
        let surface = try #require(panel.contentView as? ScreenshotPanelSurface)
        surface.wantsLayer = true
        surface.layoutSubtreeIfNeeded()
        let sheet = surface.sheet
        let layer = try #require(sheet.layer)
        let host = try #require(surface.layer)
        let margin = ScreenshotPanelSurface.margin
        let size = CGSize(width: MenuBarDropdownView.width, height: 90)
        #expect(sheet.frame == CGRect(x: margin, y: margin, width: size.width, height: size.height))

        // Where the sheet's top and bottom edges are on the surface, which counts upwards.
        let top = sheet.isFlipped ? CGFloat(0) : size.height
        let bottom = sheet.isFlipped ? size.height : CGFloat(0)
        let topAtRest = layer.convert(CGPoint(x: 150, y: top), to: host)
        let bottomAtRest = layer.convert(CGPoint(x: 150, y: bottom), to: host)
        #expect(abs(topAtRest.y - bottomAtRest.y) > size.height - 1)

        MenuBarDropdownController.draw(Motion.Pose(opacity: 1, scale: 0.5, lift: 0), on: panel, restingAt: .zero, anchorX: 150)
        let topSmall = layer.convert(CGPoint(x: 150, y: top), to: host)
        let bottomSmall = layer.convert(CGPoint(x: 150, y: bottom), to: host)
        #expect(abs(topSmall.x - topAtRest.x) < 0.001)
        #expect(abs(topSmall.y - topAtRest.y) < 0.001)
        // The bottom edge has come half-way up to the top.
        #expect(abs(bottomSmall.y - (topAtRest.y + bottomAtRest.y) / 2) < 0.001)
        // The top of the sheet is the edge nearer the top of the surface's own view.
        let topInView = sheet.convert(CGPoint(x: 150, y: top), to: surface)
        #expect(topInView.y == margin + size.height)
    }
}

/// A made-up display with a camera housing and a menu bar whose lower edge is at 967.
private let notchedDisplay = MenuBarScreen(
    frame: CGRect(x: 0, y: 0, width: 1600, height: 1000),
    visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 967),
    safeAreaTop: 32,
    topLeftArea: CGRect(x: 0, y: 968, width: 700, height: 32),
    topRightArea: CGRect(x: 900, y: 968, width: 700, height: 32)
)
/// A made-up low display with a 30 pt menu bar and a Dock 60 pt high along its lower edge.
private let lowDisplay = MenuBarScreen(
    frame: CGRect(x: 0, y: 0, width: 1200, height: 400),
    visibleFrame: CGRect(x: 0, y: 60, width: 1200, height: 310)
)

/// How high the list is. The heights of what is in it are made up here, so many
/// points a state and a row; time is moved by hand, and no panel is on screen.
@MainActor
@Suite struct MenuBarDropdownHeightTests {
    private typealias Motion = MenuBarDropdownMotion

    @MainActor
    private final class Stage {
        let desk = Desk()
        let frames = Frames()
        let controller: MenuBarDropdownController
        var closings: [KeyboardPanelController.CloseReason] = []
        var icon = CGRect(x: 1200, y: 967, width: 36, height: 33)

        init(items: Int = 3, screens: [MenuBarScreen] = [notchedDisplay]) {
            desk.found = (0..<items).map { item("item-\($0)") }
            controller = MenuBarDropdownController(model: desk.model())
            controller.listensToTheSystem = false
            controller.putsThePanelOnScreen = false
            controller.screens = { screens }
            controller.anchorFrame = { [unowned self] in icon }
            controller.pointer = { [unowned self] in CGPoint(x: icon.midX, y: icon.midY) }
            controller.reduceMotion = { false }
            controller.naturalHeight = madeUpHeight
            frames.drive(controller)
            let forget = controller.onClose
            controller.onClose = { [unowned self] reason in
                closings.append(reason)
                forget?(reason)
            }
        }

        /// Where the sheet's top and bottom edges are on the display.
        var bottom: CGFloat { controller.restingOrigin.y + ScreenshotPanelSurface.margin }
        var top: CGFloat { bottom + controller.sheetHeight }
        var left: CGFloat { controller.restingOrigin.x + ScreenshotPanelSurface.margin }

        /// The icons have been read, at last.
        func answer() {
            desk.scans.removeFirst()(MenuBarScan(items: desk.found))
        }
    }

    // MARK: - As high as what is in it

    /// One row, a few, several: the sheet is as high as they are, and hangs 4 pt
    /// under the menu bar, whose lower edge is at 967.
    @Test(arguments: [1, 3, 8])
    func theListIsAsHighAsItsRows(_ count: Int) {
        let stage = Stage(items: count)
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 60 + 40 * CGFloat(count))
        #expect(stage.top == 963)
        #expect(stage.bottom == 963 - stage.controller.sheetHeight)
        #expect(stage.left + MenuBarDropdownView.width / 2 == stage.icon.midX)
    }

    /// More rows than there is room for: the sheet stops at the most it may be, and
    /// the rows scroll. Nine rows are exactly the most here, and are not cut.
    @Test(arguments: [9, 10, 20, 60])
    func aLongListStopsAtTheMost(_ count: Int) {
        let stage = Stage(items: count)
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == MenuBarDropdownView.maximumHeight)
        #expect(stage.top == 963)
        #expect(stage.bottom == 963 - MenuBarDropdownView.maximumHeight)
    }

    /// With nothing hidden the sheet is as high as the words that say so.
    @Test func withNothingHiddenItIsAsHighAsItsWords() {
        let stage = Stage(items: 0)
        stage.controller.toggle()
        #expect(stage.controller.model.state == .loaded)
        #expect(stage.controller.sheetHeight == 120)
        #expect(stage.top == 963)
    }

    /// Without Accessibility access there is nothing to wait for: the sheet is as
    /// high as what it says about that, and comes in at once.
    @Test func withoutAccessItIsAsHighAsWhatItSays() {
        let stage = Stage()
        stage.desk.isAllowed = false
        stage.controller.toggle()
        #expect(stage.controller.model.state == .needsAccess)
        #expect(stage.controller.sheetHeight == 150)
        #expect(stage.top == 963)
        #expect(!stage.controller.isWaitingForTheIcons)
        #expect(stage.frames.runningCount == 1)
    }

    /// On a low display the sheet ends 8 pt short of the Dock, though the most would
    /// let it be higher, and still hangs 4 pt under the bar.
    @Test func onALowDisplayTheListEndsShortOfItsLowerEdge() {
        let stage = Stage(items: 20, screens: [lowDisplay])
        stage.icon = CGRect(x: 800, y: 370, width: 36, height: 30)
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 298)
        #expect(stage.top == 366)
        #expect(stage.bottom == 68)

        // A short list on the same display is as high as its rows.
        stage.controller.closeAtOnce(.command)
        stage.desk.found = [item("only")]
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 100)
        #expect(stage.top == 366)
    }

    /// Each time it opens it is fitted to what is hidden then.
    @Test func eachOpeningIsFittedAfresh() {
        let stage = Stage(items: 3)
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 180)
        stage.frames.pass(0.4)
        stage.controller.closeAtOnce(.command)

        stage.desk.found = [item("only")]
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 100)
        #expect(stage.top == 963)
        stage.frames.pass(0.4)
        stage.controller.closeAtOnce(.command)

        stage.desk.found = []
        stage.controller.toggle()
        #expect(stage.controller.sheetHeight == 120)
        #expect(stage.top == 963)
    }

    // MARK: - While the icons are read

    /// Reading the icons takes a moment. The list is open for it, with the keyboard,
    /// and clear; when the answer is there it comes in, from the start, at the
    /// height it will have. It is never seen at any other.
    @Test func itWaitsClearForTheIconsAndComesInAtItsHeight() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        let controller = stage.controller

        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.phase == .entering)
        #expect(controller.isWaitingForTheIcons)
        #expect(controller.pose.opacity == 0)
        #expect(!stage.frames.isRunning)
        #expect(controller.sheetHeight == 90)

        stage.frames.pass(0.03)
        #expect(controller.isWaitingForTheIcons)
        #expect(controller.pose.opacity == 0)

        stage.answer()
        #expect(!controller.isWaitingForTheIcons)
        #expect(controller.sheetHeight == 180)
        #expect(stage.top == 963)
        #expect(controller.phase == .entering)
        #expect(controller.pose == Motion.enterStart(reduceMotion: false))
        #expect(stage.frames.runningCount == 1)

        stage.frames.pass(0.06)
        #expect(controller.pose.opacity > 0.5)
        #expect(controller.sheetHeight == 180)

        // The moment it would have waited at most passes while it comes in: nothing
        // starts over.
        stage.frames.pass(0.04)
        #expect(stage.frames.runningCount == 1)
        #expect(stage.frames.all.count == 1)

        stage.frames.pass(0.4)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.sheetHeight == 180)
        #expect(stage.closings.isEmpty)
    }

    /// The keys are the list's while it waits, and the first row is chosen once
    /// there is one.
    @Test func theKeysAreTakenWhileItWaits() {
        let stage = Stage(items: 2)
        stage.desk.answersAtOnce = false
        stage.controller.toggle()
        #expect(stage.controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(stage.controller.model.selection == nil)
        stage.answer()
        #expect(stage.controller.model.selection == 0)
        #expect(stage.controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(stage.controller.model.selection == 1)
    }

    /// When the reading takes longer than the moment, the list comes in saying that
    /// it is looking. The answer then changes its height where it hangs: the top
    /// edge stays, the bottom moves, and the coming in goes on from where it was.
    @Test func whenTheReadingTakesLongItComesInAndGrowsWhereItHangs() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        let controller = stage.controller

        controller.toggle()
        stage.frames.pass(MenuBarDropdownController.patience + 0.01)
        #expect(!controller.isWaitingForTheIcons)
        #expect(controller.phase == .entering)
        #expect(stage.frames.runningCount == 1)
        #expect(controller.sheetHeight == 90)
        #expect(stage.top == 963)
        #expect(stage.bottom == 873)

        stage.frames.pass(0.05)
        let before = controller.pose
        #expect(before.opacity > 0)
        #expect(before.scale < 1)
        let left = stage.left
        let anchorX = controller.anchorX

        stage.answer()
        #expect(controller.sheetHeight == 180)
        // Grown downwards: the same top edge, a lower bottom edge, the same place
        // from side to side, the same point to grow from.
        #expect(stage.top == 963)
        #expect(stage.bottom == 783)
        #expect(stage.left == left)
        #expect(controller.anchorX == anchorX)
        // The motion is the one that was under way, where it was.
        #expect(controller.pose == before)
        #expect(controller.phase == .entering)
        #expect(stage.frames.runningCount == 1)
        #expect(stage.frames.all.count == 1)

        stage.frames.pass(0.4)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(controller.sheetHeight == 180)
        #expect(stage.top == 963)
    }

    /// An answer that comes when the list has settled changes its height and nothing
    /// else: it does not come in again.
    @Test func anAnswerAfterItHasSettledOnlyChangesTheHeight() {
        let stage = Stage(items: 20)
        stage.desk.answersAtOnce = false
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(1)
        #expect(controller.phase == .shown)
        #expect(controller.sheetHeight == 90)

        stage.answer()
        #expect(controller.sheetHeight == MenuBarDropdownView.maximumHeight)
        #expect(stage.top == 963)
        #expect(controller.phase == .shown)
        #expect(controller.pose == Motion.shown)
        #expect(!stage.frames.isRunning)
        #expect(stage.frames.all.count == 1)
    }

    /// The list can shrink as well: nothing was hidden after all.
    @Test func itShrinksUpwardsToTheMenuBarToo() {
        let stage = Stage(items: 0)
        stage.desk.isAllowed = true
        stage.desk.answersAtOnce = false
        stage.controller.naturalHeight = { $0.state == .loading ? 200 : madeUpHeight($0) }
        stage.controller.toggle()
        stage.frames.pass(1)
        #expect(stage.controller.sheetHeight == 200)
        #expect(stage.bottom == 763)

        stage.answer()
        #expect(stage.controller.sheetHeight == 120)
        #expect(stage.top == 963)
        #expect(stage.bottom == 843)
    }

    /// Near the edge of the display the sheet is kept on it and grows from under the
    /// icon, off its middle. A change of height leaves both as they were.
    @Test func nearAnEdgeAChangeOfHeightLeavesItWhereItIs() {
        let stage = Stage(items: 4)
        stage.icon = CGRect(x: 1540, y: 967, width: 36, height: 33)
        stage.desk.answersAtOnce = false
        stage.controller.toggle()
        stage.frames.pass(0.2)
        #expect(stage.left + MenuBarDropdownView.width == 1592)
        #expect(stage.controller.anchorX == 266)

        stage.answer()
        #expect(stage.controller.sheetHeight == 220)
        #expect(stage.left + MenuBarDropdownView.width == 1592)
        #expect(stage.controller.anchorX == 266)
        #expect(stage.top == 963)
    }

    // MARK: - Closing while the icons are read

    /// Closed while it is still clear and waiting: there is nothing to go away, so
    /// it is closed at once. The moment it would have waited passes, and the answer
    /// comes, and neither shows it.
    @Test func closedWhileItWaitsItIsGoneAtOnce() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        let controller = stage.controller

        controller.toggle()
        #expect(controller.isWaitingForTheIcons)
        controller.toggle()
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(!controller.isWaitingForTheIcons)
        #expect(stage.closings == [.toggledOff])

        stage.frames.pass(1)
        stage.answer()
        stage.frames.pass(1)
        #expect(controller.phase == .hidden)
        #expect(!controller.isOpen)
        #expect(stage.frames.all.isEmpty)
        #expect(stage.closings == [.toggledOff])
        // Asked for again, it opens as ever.
        stage.desk.answersAtOnce = true
        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.sheetHeight == 180)
    }

    /// Escape while it waits closes it at once too.
    @Test func escapeWhileItWaitsClosesIt() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        stage.controller.toggle()
        #expect(stage.controller.handleKey(keyDown(KeyCode.escape)))
        #expect(!stage.controller.isOpen)
        #expect(stage.closings == [.command])
    }

    /// An answer that comes while the list is going away changes its height and
    /// does not bring it back: it goes on going, and closes.
    @Test func anAnswerWhileItGoesDoesNotBringItBack() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        let controller = stage.controller
        controller.toggle()
        stage.frames.pass(1)
        controller.close(.command)
        stage.frames.pass(0.05)
        let halfGone = controller.pose
        #expect(controller.phase == .leaving)

        stage.answer()
        #expect(controller.sheetHeight == 180)
        #expect(stage.top == 963)
        #expect(controller.phase == .leaving)
        #expect(controller.pose == halfGone)
        #expect(stage.frames.runningCount == 1)

        stage.frames.pass(0.2)
        #expect(controller.phase == .hidden)
        #expect(stage.closings == [.command])
    }

    /// An answer for a list that has closed is dropped: nothing is fitted to it.
    @Test func anAnswerAfterItHasClosedDoesNothing() {
        let stage = Stage(items: 3)
        stage.desk.answersAtOnce = false
        stage.controller.toggle()
        stage.frames.pass(1)
        stage.controller.closeAtOnce(.command)
        stage.answer()
        #expect(stage.controller.sheetHeight == 90)
        #expect(!stage.controller.isOpen)
        #expect(stage.controller.model.items.isEmpty)
    }

    // MARK: - The panel's window

    /// A panel made and never shown. Its window takes the size of the sheet plus the
    /// clear margin all round, with the sheet's top edge where it is told, and the
    /// sheet and the list in it fill it, at every height.
    @Test func theWindowKeepsItsTopEdgeWhenTheSheetChangesHeight() throws {
        let stage = Stage()
        let panel = stage.controller.makePanel()
        let surface = try #require(panel.contentView as? ScreenshotPanelSurface)
        let margin = ScreenshotPanelSurface.margin
        let width = MenuBarDropdownView.width
        // The sheet's top edge is to be at 800, its left edge at 500.
        for height in [90, 228, 420, 120] as [CGFloat] {
            let resting = CGPoint(x: 500 - margin, y: 800 - height - margin)
            MenuBarDropdownController.size(panel, forSheetOfHeight: height, restingAt: resting, lift: 0)
            #expect(panel.frame == CGRect(x: 500 - margin, y: 800 - height - margin, width: width + 2 * margin, height: height + 2 * margin))
            #expect(panel.frame.maxY == 800 + margin)
            // The margin is kept all round, and the list fills the sheet.
            #expect(surface.frame.size == panel.frame.size)
            #expect(surface.sheet.frame == CGRect(x: margin, y: margin, width: width, height: height))
            let hosting = try #require(surface.sheet.subviews.compactMap { $0.firstDescendant(NSHostingView<MenuBarDropdownView>.self) }.first)
            #expect(hosting.frame.size == CGSize(width: width, height: height))
        }
    }

    /// On its way in the window is a little above its resting place. A change of
    /// height then keeps it that much above.
    @Test func aChangeOfHeightOnTheWayInKeepsTheLift() {
        let stage = Stage()
        let panel = stage.controller.makePanel()
        let margin = ScreenshotPanelSurface.margin
        MenuBarDropdownController.size(panel, forSheetOfHeight: 228, restingAt: CGPoint(x: 464, y: 536), lift: 6)
        #expect(panel.frame.origin == CGPoint(x: 464, y: 542))
        #expect(panel.frame.maxY == 800 + margin + 6)
    }

    /// The sheet is sized about its top edge at whatever height it has: after a
    /// change of height the top edge is still the one that stays.
    @Test func afterAChangeOfHeightTheSheetIsStillSizedAboutItsTopEdge() throws {
        let stage = Stage()
        let panel = stage.controller.makePanel()
        let surface = try #require(panel.contentView as? ScreenshotPanelSurface)
        surface.wantsLayer = true
        let layer = try #require(surface.sheet.layer)
        let host = try #require(surface.layer)
        let margin = ScreenshotPanelSurface.margin

        for height in [90, 300] as [CGFloat] {
            let resting = CGPoint(x: 464, y: 800 - height - margin)
            MenuBarDropdownController.draw(Motion.shown, on: panel, restingAt: resting, anchorX: 150)
            MenuBarDropdownController.size(panel, forSheetOfHeight: height, restingAt: resting, lift: 0)
            let sheet = surface.sheet
            #expect(sheet.bounds.height == height)
            let top = sheet.isFlipped ? CGFloat(0) : height
            let bottom = sheet.isFlipped ? height : CGFloat(0)
            let topAtRest = layer.convert(CGPoint(x: 150, y: top), to: host)
            let bottomAtRest = layer.convert(CGPoint(x: 150, y: bottom), to: host)

            MenuBarDropdownController.draw(Motion.Pose(opacity: 1, scale: 0.5, lift: 0), on: panel, restingAt: resting, anchorX: 150)
            let topSmall = layer.convert(CGPoint(x: 150, y: top), to: host)
            let bottomSmall = layer.convert(CGPoint(x: 150, y: bottom), to: host)
            #expect(abs(topSmall.y - topAtRest.y) < 0.001)
            #expect(abs(bottomSmall.y - (topAtRest.y + bottomAtRest.y) / 2) < 0.001)
            #expect(panel.frame.maxY == 800 + margin)
        }
    }
}

private extension NSView {
    /// This view or the first one under it of a kind.
    func firstDescendant<V: NSView>(_ kind: V.Type) -> V? {
        if let found = self as? V {
            return found
        }
        for subview in subviews {
            if let found = subview.firstDescendant(kind) {
                return found
            }
        }
        return nil
    }
}

/// How high the list really is: the view itself, laid out off-screen with made-up
/// items. The numbers follow the system's fonts, so these compare heights with each
/// other and with wide bounds, and name none.
@MainActor
@Suite struct MenuBarDropdownNaturalHeightTests {
    /// A model that reads no menu bar: it is told what was found, or is left waiting.
    private func model(_ items: [OtherMenuBarItem], allowed: Bool = true, answers: Bool = true, shown: Bool = false) -> MenuBarDropdownModel {
        var environment = MenuBarDropdownModel.Environment()
        environment.isAllowed = { allowed }
        environment.scan = { answer in
            if answers {
                answer(MenuBarScan(items: items))
            }
        }
        environment.isShownInMenuBar = { shown }
        environment.log = { _ in }
        let model = MenuBarDropdownModel(environment: environment)
        model.reload()
        return model
    }

    private func rows(_ count: Int) -> [OtherMenuBarItem] {
        (0..<count).map { item("row-\($0)") }
    }

    private func height(_ model: MenuBarDropdownModel) -> CGFloat {
        MenuBarDropdownView.naturalHeight(of: model)
    }

    /// While the icons are read, with none hidden, and without access: each is as
    /// high as its few words and the button, far below the most, and in whole points.
    @Test func theStatesWithoutRowsAreAsHighAsTheirWords() {
        let loading = model([], answers: false)
        let empty = model([])
        let access = model([], allowed: false)
        #expect(loading.state == .loading)
        #expect(empty.state == .loaded)
        #expect(access.state == .needsAccess)

        for state in [loading, empty, access] {
            #expect(height(state) > 60)
            #expect(height(state) < 200)
            #expect(height(state) == height(state).rounded())
            #expect(MenuBarDropdownView.size(for: state) == CGSize(width: MenuBarDropdownView.width, height: height(state)))
        }
        // One line of words is lower than a line and an explanation.
        #expect(height(loading) < height(empty))
        #expect(height(loading) < height(access))
    }

    /// Every row adds its own height, the same for rows of the same kind, and the
    /// first row is not lost in room kept for more.
    @Test func everyRowAddsItsOwnHeight() {
        let heights = (1...6).map { height(model(rows($0))) }
        let steps = zip(heights, heights.dropFirst()).map { $1 - $0 }
        // To the point: the heights are in whole points, a row need not be.
        #expect(steps.allSatisfy { abs($0 - steps[0]) <= 1 })
        #expect(steps[0] > 20)
        #expect(steps[0] < 50)
        // One row: the row, the room around it, and the button.
        #expect(heights[0] < steps[0] + 80)
        #expect(heights[0] > steps[0])
    }

    /// A row that says whose the icon is has a second line and is higher for it.
    @Test func aRowWithTwoLinesIsHigher() {
        let plain = height(model([item("a"), item("b")]))
        let detailed = height(model([item("a"), item("b", detail: "Sample Notes")]))
        #expect(detailed > plain)
        #expect(detailed < plain + 30)
    }

    /// The most holds ten rows; with many more the view would be higher than the
    /// most, and is drawn at the most, where the rows scroll.
    @Test func theMostHoldsTenRowsAndCutsALongList() {
        let ten = model(rows(10))
        #expect(height(ten) <= MenuBarDropdownView.maximumHeight)
        #expect(MenuBarDropdownView.size(for: ten).height == height(ten))

        let many = model(rows(40))
        #expect(height(many) > MenuBarDropdownView.maximumHeight * 2)
        #expect(MenuBarDropdownView.size(for: many) == CGSize(width: MenuBarDropdownView.width, height: MenuBarDropdownView.maximumHeight))
        #expect(height(model(rows(14))) > MenuBarDropdownView.maximumHeight)
    }

    /// A count or a dot at the end of a row leaves the row as high as it was, on one
    /// line or two: the list is measured with the rows it is drawn with.
    @Test func aBadgeDoesNotMakeARowHigher() {
        let plain = height(model([item("a"), item("b"), item("c", detail: "Sample Notes")]))
        let counted = height(model([item("a", badge: "3"), item("b", badge: "●"), item("c", detail: "Sample Notes", badge: "999+")]))
        #expect(counted == plain)
        // And the made-up items of the drawing, some with badges, are as high as
        // the same rows without.
        let samples = CommandLineTool.sampleExtras()
        let bare = samples.map { item($0.id, title: $0.title, detail: $0.detail) }
        #expect(samples.contains { $0.badge != nil })
        #expect(height(model(samples)) == height(model(bare)))
    }

    /// The button says one thing or the other, and the list is as high either way.
    @Test func theButtonsWordsDoNotChangeTheHeight() {
        let hidden = model(rows(3))
        let shown = model(rows(3), shown: true)
        #expect(hidden.toggleTitle == "Show in menu bar")
        #expect(shown.toggleTitle == "Hide in menu bar")
        #expect(height(shown) == height(hidden))
    }

    /// The panel measures the view itself unless a test says otherwise.
    @Test func thePanelMeasuresTheView() {
        let desk = Desk()
        desk.found = rows(3)
        let controller = MenuBarDropdownController(model: desk.model())
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
        controller.screens = { [MenuBarScreen(frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 968))] }
        controller.anchorFrame = { CGRect(x: 1200, y: 968, width: 36, height: 32) }
        controller.pointer = { CGPoint(x: 1218, y: 984) }
        controller.everyFrame = { _ in {} }
        controller.after = { _, _ in }
        controller.toggle()
        #expect(controller.sheetHeight == MenuBarDropdownView.naturalHeight(of: controller.model))
        #expect(controller.sheetHeight < MenuBarDropdownView.maximumHeight)
        #expect(controller.restingOrigin.y + ScreenshotPanelSurface.margin + controller.sheetHeight == 964)
    }
}

@MainActor
@Suite struct MenuBarDropdownDrawingTests {
    /// Drawn off-screen with made-up items, in each of its states, as high as it is
    /// in that state.
    @Test(arguments: ["list", "many", "empty", "access", "loading"])
    func theListIsDrawn(_ state: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("\(state).png")

        #expect(CommandLineTool.run(["--snapshot-menu-bar-list", file.path, state]) == 0)

        let drawn = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
        let size = MenuBarDropdownView.size(for: CommandLineTool.menuBarListModel(state: state))
        #expect(drawn.pixelsWide >= Int(size.width))
        let scale = CGFloat(drawn.pixelsWide) / size.width
        #expect(CGFloat(drawn.pixelsHigh) == size.height * scale)
        // More than fit are drawn at the most the list is high; anything else is lower.
        if state == "many" {
            #expect(size.height == MenuBarDropdownView.maximumHeight)
        } else {
            #expect(size.height < MenuBarDropdownView.maximumHeight)
        }
        #expect(CommandLineTool.run(["--snapshot-menu-bar-list"]) == 2)
    }

    @Test func theStatesThatAreDrawn() {
        #expect(CommandLineTool.menuBarListModel(state: "list").items.count == 6)
        #expect(CommandLineTool.menuBarListModel(state: nil).items.count == 6)
        // The chosen row is one with a count, so that the drawing shows a count on a chosen row.
        let list = CommandLineTool.menuBarListModel(state: "list")
        #expect(list.selection.map { list.items[$0].badge } == "3")
        #expect(CommandLineTool.menuBarListModel(state: "many").items.count == 16)
        #expect(CommandLineTool.menuBarListModel(state: "empty").state == .loaded)
        #expect(CommandLineTool.menuBarListModel(state: "empty").items.isEmpty)
        #expect(CommandLineTool.menuBarListModel(state: "access").state == .needsAccess)
        #expect(CommandLineTool.menuBarListModel(state: "loading").state == .loading)
    }

    /// The made-up items are no app's: every name says it is a sample.
    @Test func theSampleItemsAreMadeUp() {
        let samples = CommandLineTool.sampleExtras()
        #expect(samples.count == 6)
        #expect(samples.allSatisfy { $0.pid == 0 && $0.element == nil })
        #expect(samples.allSatisfy { ($0.detail ?? $0.title).hasPrefix("Sample ") })

        // Asked for more than there are names, they are still samples, each its own.
        let many = CommandLineTool.sampleExtras(count: 16)
        #expect(many.count == 16)
        #expect(Set(many.map(\.id)).count == 16)
        #expect(Set(many.map { "\($0.title) \($0.detail ?? "")" }).count == 16)
        #expect(many.allSatisfy { $0.pid == 0 && $0.element == nil })
        #expect(many.allSatisfy { ($0.detail ?? $0.title).hasPrefix("Sample ") })
    }

    /// The made-up items say of themselves what items in a menu bar say, and are
    /// labelled the way real ones are: a count with a space before it becomes a
    /// badge on a row called by the app's name, a lone dot likewise, and a count
    /// beside a description keeps the description.
    @Test func theSampleItemsShowEveryKindOfRow() throws {
        let samples = CommandLineTool.sampleExtras()
        let mail = try #require(samples.first { $0.title == "Sample Mail" })
        #expect(mail.detail == nil)
        #expect(mail.badge == "3")
        let radio = try #require(samples.first { $0.title == "Sample Radio" })
        #expect(radio.detail == nil)
        #expect(radio.badge == "●")
        let chat = try #require(samples.first { $0.detail == "Sample Chat" })
        #expect(chat.title == "Inbox")
        #expect(chat.badge == "99+")
        let notes = try #require(samples.first { $0.detail == "Sample Notes" })
        #expect(notes.title == "Sync status")
        #expect(notes.badge == nil)
        #expect(samples.filter { $0.badge == nil && $0.detail == nil }.count == 2)

        // Nothing in any row begins or ends with a space.
        for text in samples.flatMap({ [$0.title, $0.detail, $0.badge].compactMap { $0 } }) {
            #expect(text == text.trimmingCharacters(in: .whitespacesAndNewlines))
            #expect(!text.isEmpty)
        }
        // More than fit keep their badges.
        #expect(CommandLineTool.sampleExtras(count: 16).filter { $0.badge != nil }.count == 7)
    }

    /// One row drawn off-screen, with and without a count. The count is at the end
    /// of the row and nowhere else: the icon and the name are drawn the same, in the
    /// same place, and the row is the same size.
    @Test(arguments: ["3", "99+", "●"])
    func aBadgeIsDrawnAtTheEndOfTheRowAndMovesNothing(_ badge: String) throws {
        let plain = try drawn(MenuBarDropdownRow(item: item("mail", title: "Sample Mail"), isSelected: false))
        let counted = try drawn(MenuBarDropdownRow(item: item("mail", title: "Sample Mail", badge: badge), isSelected: false))
        #expect(counted.pixelsWide == plain.pixelsWide)
        #expect(counted.pixelsHigh == plain.pixelsHigh)

        let wide = plain.pixelsWide
        func differs(in columns: Range<Int>) -> Bool {
            for x in columns {
                for y in 0..<plain.pixelsHigh where plain.colorAt(x: x, y: y) != counted.colorAt(x: x, y: y) {
                    return true
                }
            }
            return false
        }
        // The first three quarters, with the icon and the name: the same.
        #expect(!differs(in: 0..<(wide * 3 / 4)))
        // The last fifth has the badge.
        #expect(differs(in: (wide * 4 / 5)..<wide))
    }

    /// A chosen row draws its count too, in other colours than a row that is not.
    @Test func aChosenRowDrawsItsCountToo() throws {
        let plain = try drawn(MenuBarDropdownRow(item: item("mail", title: "Sample Mail"), isSelected: true))
        let counted = try drawn(MenuBarDropdownRow(item: item("mail", title: "Sample Mail", badge: "3"), isSelected: true))
        var different = 0
        for x in (plain.pixelsWide * 4 / 5)..<plain.pixelsWide {
            for y in 0..<plain.pixelsHigh where plain.colorAt(x: x, y: y) != counted.colorAt(x: x, y: y) {
                different += 1
            }
        }
        #expect(different > 20)
    }

    /// Draws a row off-screen, in a window that is never shown, on a plain background.
    private func drawn(_ row: MenuBarDropdownRow) throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let size = CGSize(width: 284, height: 30)
        let view = NSHostingView(rootView: row
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .withoutAnimations())
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    @Test func theWordsOfTheListAreInSentenceCase() {
        let words = ["Show in menu bar", "Hide in menu bar", MenuBarDropdownView.tip]
        for text in words {
            #expect(text != text.uppercased())
            #expect(text.first?.isUppercase == true)
        }
    }
}
