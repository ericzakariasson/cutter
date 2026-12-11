import AppKit
import SwiftUI
import Testing

@testable import Cutter
import CutterCore

/// Made-up menu bar items. No test reads a menu bar: what the list shows is put in by hand.
private func item(_ id: String, title: String? = nil, detail: String? = nil, section: OtherMenuBarItem.Section = .hidden) -> OtherMenuBarItem {
    OtherMenuBarItem(
        id: id, pid: 100, title: title ?? "Sample \(id)", detail: detail, icon: nil,
        frame: CGRect(x: -100, y: 0, width: 24, height: 22), section: section
    )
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

    /// The panel has the size of the list plus the clear margin around the sheet.
    /// The system is told not to animate it, as with Cutter's other panels: the
    /// list's coming and going is Cutter's own, and the only one.
    @Test func thePanelIsCompactAndTheSystemDoesNotAnimateIt() {
        let panel = controller(Desk()).makePanel()
        #expect(panel.animationBehavior == .none)
        // Clear until it is asked for.
        #expect(panel.alphaValue == 0)
        #expect(panel.frame.size == CGSize(
            width: MenuBarDropdownView.size.width + 2 * ScreenshotPanelSurface.margin,
            height: MenuBarDropdownView.size.height + 2 * ScreenshotPanelSurface.margin
        ))
        #expect(MenuBarDropdownView.size.width <= 320)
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
        #expect(stage.controller.anchorX == MenuBarDropdownView.size.width / 2)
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
            width: MenuBarDropdownView.size.width + 2 * ScreenshotPanelSurface.margin,
            height: MenuBarDropdownView.size.height + 2 * ScreenshotPanelSurface.margin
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
        let size = MenuBarDropdownView.size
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

@MainActor
@Suite struct MenuBarDropdownDrawingTests {
    /// Drawn off-screen with made-up items, in each of its states.
    @Test(arguments: ["list", "empty", "access"])
    func theListIsDrawn(_ state: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("\(state).png")

        #expect(CommandLineTool.run(["--snapshot-menu-bar-list", file.path, state]) == 0)

        let drawn = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
        #expect(CGFloat(drawn.pixelsWide) / CGFloat(drawn.pixelsHigh) == MenuBarDropdownView.size.width / MenuBarDropdownView.size.height)
        #expect(drawn.pixelsWide >= Int(MenuBarDropdownView.size.width))
        #expect(CommandLineTool.run(["--snapshot-menu-bar-list"]) == 2)
    }

    /// The made-up items are no app's: every name says it is a sample.
    @Test func theSampleItemsAreMadeUp() {
        let samples = CommandLineTool.sampleExtras()
        #expect(samples.count == 5)
        #expect(samples.allSatisfy { $0.pid == 0 && $0.element == nil })
        #expect(samples.allSatisfy { ($0.detail ?? $0.title).hasPrefix("Sample ") })
    }

    @Test func theWordsOfTheListAreInSentenceCase() {
        let words = ["Show in menu bar", "Hide in menu bar", MenuBarDropdownView.tip]
        for text in words {
            #expect(text != text.uppercased())
            #expect(text.first?.isUppercase == true)
        }
    }
}
