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
        environment.log = { [unowned self] in log.append($0) }
        return MenuBarDropdownModel(environment: environment)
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
        #expect(desk.events == ["close", "toggle"])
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
        #expect(desk.events == ["close", "open b"])

        model.open(model.items[0])
        #expect(desk.events == ["close", "open b", "close", "open a"])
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
        #expect(desk.events == ["close", "toggle"])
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

    private func controller(_ desk: Desk) -> MenuBarDropdownController {
        let controller = MenuBarDropdownController(model: desk.model())
        controller.listensToTheSystem = false
        controller.putsThePanelOnScreen = false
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
        let controller = controller(desk)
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
        #expect(!controller.isOpen)
    }

    @Test func aClickOnTheIconOpensTheListAndAnotherClosesIt() {
        let desk = Desk()
        desk.found = [item("timer")]
        let controller = controller(desk)

        controller.toggle()
        #expect(controller.isOpen)
        #expect(controller.model.items.count == 1)

        controller.toggle()
        #expect(!controller.isOpen)
        // What was listed is let go of when the list closes.
        #expect(controller.model.items.isEmpty)
    }

    /// A click on Cutter's icon while the list is open reaches Cutter twice: as a click
    /// outside the list, which closes it, and as a click on the icon. The second must
    /// not open it again.
    @Test func theClickThatClosedTheListDoesNotOpenItAgain() {
        let desk = Desk()
        let controller = controller(desk)
        var time = Date(timeIntervalSinceReferenceDate: 1_000)
        controller.now = { time }
        controller.toggle()

        controller.close(.clickElsewhere)
        time += 0.05
        controller.toggle()
        #expect(!controller.isOpen)

        // The next click, a moment later, opens it as usual.
        time += 1
        controller.toggle()
        #expect(controller.isOpen)

        // Closed with Escape, the next click opens it at once.
        controller.close(.command)
        time += 0.05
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
        let controller = controller(desk)
        controller.toggle()
        #expect(controller.handleKey(keyDown(KeyCode.downArrow)))
        #expect(controller.model.selection == 1)
        #expect(!controller.handleKey(keyDown(KeyCode.tab)))
        #expect(!controller.handleKey(keyDown(KeyCode.s, [.control, .command])))
        #expect(controller.handleKey(keyDown(KeyCode.escape)))
        #expect(!controller.isOpen)
    }

    /// The panel is like Cutter's others: it does not animate, and it has the size of
    /// the list plus the clear margin around the sheet.
    @Test func thePanelIsCompactAndDoesNotAnimate() {
        let panel = controller(Desk()).makePanel()
        #expect(panel.animationBehavior == .none)
        #expect(panel.frame.size == CGSize(
            width: MenuBarDropdownView.size.width + 2 * ScreenshotPanelSurface.margin,
            height: MenuBarDropdownView.size.height + 2 * ScreenshotPanelSurface.margin
        ))
        #expect(MenuBarDropdownView.size.width <= 320)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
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
