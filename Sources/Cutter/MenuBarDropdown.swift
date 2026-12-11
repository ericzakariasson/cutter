import AppKit
import CutterCore
import SwiftUI

/// The state behind the list of hidden menu bar icons that drops down from Cutter's icon.
///
/// The list is read anew each time it opens and kept only while it is open. Nothing in
/// it is logged: the log gets how many items were listed.
final class MenuBarDropdownModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded
        /// Cutter has no Accessibility access, which is how the icons are read.
        case needsAccess
    }

    enum Command: Equatable {
        case move(Int)
        /// Open the selected item.
        case open
        /// Show the hidden icons in the menu bar itself, or hide them there again.
        case toggleInMenuBar
        case close
    }

    /// Everything the model does to the world, replaceable in tests.
    struct Environment {
        var isAllowed: () -> Bool = { MenuBarExtrasScanner.isAllowed }
        /// Reads the menu bar's items and answers on the main thread.
        var scan: (@escaping (MenuBarScan) -> Void) -> Void = { MenuBarExtrasScanner.scan(then: $0) }
        /// Which of the items found are hidden icons. Set by the app delegate.
        var hidden: (MenuBarScan) -> [OtherMenuBarItem] = { $0.items }
        /// Whether the hidden icons are showing in the menu bar right now.
        var isShownInMenuBar: () -> Bool = { false }
        var open: (OtherMenuBarItem) -> Void = { _ in }
        var toggleInMenuBar: () -> Void = {}
        /// Closes the list the way Escape does.
        var close: () -> Void = {}
        /// Closes the list without its going-away, for what leads straight on to
        /// something else in the menu bar. Set by the panel's controller.
        var closeAtOnce: () -> Void = {}
        /// Counts only.
        var log: (String) -> Void = { NSLog("Cutter: menu bar: %@", $0) }
    }

    @Published private(set) var state = State.loading
    @Published private(set) var items: [OtherMenuBarItem] = []
    @Published var selection: Int?
    @Published private(set) var isShownInMenuBar = false

    var environment: Environment
    private var generation = 0

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    /// Reads the hidden icons. Called when the list opens.
    func reload() {
        generation += 1
        let request = generation
        isShownInMenuBar = environment.isShownInMenuBar()
        items = []
        selection = nil
        guard environment.isAllowed() else {
            state = .needsAccess
            return
        }
        state = .loading
        environment.scan { [weak self] all in
            guard let self, request == self.generation else {
                return
            }
            self.items = self.environment.hidden(all)
            self.selection = self.items.isEmpty ? nil : 0
            self.state = .loaded
            self.environment.log("\(self.items.count) hidden item(s) listed")
        }
    }

    /// The list has closed: what it held is let go of.
    func forget() {
        generation += 1
        items = []
        selection = nil
    }

    func perform(_ command: Command) {
        switch command {
        case .move(let step):
            guard !items.isEmpty else {
                return
            }
            let next = (selection ?? (step > 0 ? -1 : items.count)) + step
            selection = min(max(next, 0), items.count - 1)
        case .open:
            if let selection, items.indices.contains(selection) {
                open(items[selection])
            }
        case .toggleInMenuBar:
            environment.closeAtOnce()
            environment.toggleInMenuBar()
        case .close:
            environment.close()
        }
    }

    /// Opens an item: the list goes at once, and the item is pressed where it is in
    /// the menu bar.
    func open(_ item: OtherMenuBarItem) {
        environment.closeAtOnce()
        environment.open(item)
    }

    var toggleTitle: String {
        isShownInMenuBar ? "Hide in menu bar" : "Show in menu bar"
    }

    /// What a key press in the list means, or nil when the list has no use for it.
    static func command(for event: NSEvent) -> Command? {
        guard event.type == .keyDown, KeyCombo.Modifiers(event.modifierFlags).isEmpty else {
            return nil
        }
        switch event.keyCode {
        case KeyCode.upArrow: return .move(-1)
        case KeyCode.downArrow: return .move(1)
        case KeyCode.returnKey, KeyCode.keypadEnter: return .open
        case KeyCode.space: return .toggleInMenuBar
        case KeyCode.escape: return .close
        default: return nil
        }
    }
}

/// The list itself. The panel's surface, glass or blur, is `ScreenshotPanelSurface`.
struct MenuBarDropdownView: View {
    @ObservedObject var model: MenuBarDropdownModel
    /// A plain background for drawing the view off-screen.
    var opaqueBackground = false

    static let size = CGSize(width: 300, height: 316)
    static let tip = "Hold ⌘ and drag icons left of the divider to hide them."

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(opaqueBackground ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .withoutAnimations()
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            // Words, not a spinner: nothing in the panel moves.
            note("Looking for hidden icons…", detail: nil)
        case .needsAccess:
            note(
                "Cutter needs Accessibility access to list hidden icons",
                detail: "Allow it under System Settings > Privacy & Security > Accessibility. Show in menu bar works without."
            )
        case .loaded where model.items.isEmpty:
            note("No hidden icons", detail: Self.tip)
        case .loaded:
            list
        }
    }

    private func note(_ title: String, detail: String?) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        MenuBarDropdownRow(item: item, isSelected: model.selection == index)
                            .id(item.id)
                            .onTapGesture {
                                model.open(item)
                            }
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selection) { selected in
                if let selected, model.items.indices.contains(selected) {
                    proxy.scrollTo(model.items[selected].id)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(model.toggleTitle) {
                model.perform(.toggleInMenuBar)
            }
            .buttonStyle(.bordered)
            .focusable(false)
            .help("Show the hidden icons in the menu bar itself, to use or rearrange them")
            Spacer()
            if model.state == .loaded, !model.items.isEmpty {
                Text(model.items.count == 1 ? "1 hidden" : "\(model.items.count) hidden")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// One hidden icon: its app's icon, what it is called, and whose it is.
private struct MenuBarDropdownRow: View {
    let item: OtherMenuBarItem
    let isSelected: Bool

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if let icon = item.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "menubar.rectangle")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8) : Color.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.primary.opacity(isHovered ? 0.08 : 0))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.map { "\(item.title), \($0)" } ?? item.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
    }

    /// Whose the icon is, and where it is when that is under a camera housing.
    private var detail: String? {
        let place = item.section == .behindHousing ? "Behind the camera housing" : nil
        return [item.detail, place].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

/// Shows and hides the list under Cutter's icon. It is a panel like the others: it has
/// the keyboard while it is open, never makes Cutter the active app, and closes on
/// Escape, on a click elsewhere, and when anything else takes the keyboard.
///
/// Unlike the others it comes and goes with a little motion; see `MenuBarDropdownMotion`.
/// Coming in changes nothing about when it is open: it has the keyboard from the
/// first moment. Going away comes before closing: the list stays open, with the
/// keyboard, for the tenth of a second it takes, and a click on Cutter's icon in that
/// time turns it round. What leads straight on to something else in the menu bar,
/// choosing an item or showing the icons there, closes it at once instead.
final class MenuBarDropdownController: KeyboardPanelController {
    /// A click on Cutter's icon while the list is open can reach Cutter twice: as
    /// something outside the list, which closes it, and as a click on the icon, which
    /// asks for the list. Asked this soon after such a click, it stays closed.
    static let reopenGuard: TimeInterval = 0.35
    /// The room between the menu bar and the list.
    static let gap: CGFloat = 4

    enum Phase: Equatable {
        case hidden
        case entering
        case shown
        case leaving
    }

    let model: MenuBarDropdownModel
    /// Where Cutter's icon is on screen.
    var anchorFrame: () -> CGRect? = { nil }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var screens: () -> [MenuBarScreen] = { MenuBarCleanupController.currentScreens() }
    var now: () -> Date = { Date() }
    /// Whether the user has asked macOS for less motion. Then the list only fades.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Calls back with the time, in seconds, for every frame until the returned
    /// closure is called. Tests move the time themselves.
    var everyFrame: (@escaping (TimeInterval) -> Void) -> () -> Void = MenuBarDropdownController.frameTimer
    var after: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private(set) var phase = Phase.hidden
    /// How the sheet is drawn right now.
    private(set) var pose = MenuBarDropdownMotion.shown
    private var clickedAwayAt: Date?
    /// Why the list is going away, while it is.
    private var leavingReason: CloseReason?
    /// Goes up with every start and stop of a motion, so that a frame or a deadline
    /// of an earlier one does nothing.
    private var motion = 0
    private var stopFrames: (() -> Void)?
    /// How many frames the motion under way has drawn. For the log.
    private var framesDrawn = 0
    /// Where the panel's window is when the sheet is at rest.
    private var restingOrigin = CGPoint.zero
    /// Where along the sheet's top edge it grows from, from its left edge.
    private(set) var anchorX = MenuBarDropdownView.size.width / 2

    init(model: MenuBarDropdownModel = MenuBarDropdownModel()) {
        self.model = model
        super.init(name: "menu bar list")
        model.environment.close = { [weak self] in
            self?.close(.command)
        }
        model.environment.closeAtOnce = { [weak self] in
            self?.closeAtOnce(.command)
        }
        onClose = { [weak self] _ in
            self?.model.forget()
        }
    }

    // MARK: - Opening and closing

    override func toggle() {
        if phase == .leaving {
            // Going away because of a click outside it: this is that same click, on
            // Cutter's icon. It goes on going. Going away by its own doing, Escape
            // or the icon, a click on the icon turns it round.
            if leavingReason != .command, leavingReason != .toggledOff {
                clickedAwayAt = nil
                return
            }
            leavingReason = nil
            beginMotion(.entering)
            return
        }
        if !isOpen, let clickedAwayAt, now().timeIntervalSince(clickedAwayAt) < Self.reopenGuard {
            self.clickedAwayAt = nil
            return
        }
        super.toggle()
    }

    override func open() {
        model.reload()
        present()
    }

    override func present() {
        // The panel is clear when it is put on screen, in the place every panel
        // starts from, and is moved to its own before anything of it shows.
        panel?.alphaValue = 0
        super.present()
        let margin = ScreenshotPanelSurface.margin
        let sheet = MenuBarDropdownView.size
        let anchor = anchor()
        restingOrigin = Self.origin(
            forPanelOfSize: CGSize(width: sheet.width + 2 * margin, height: sheet.height + 2 * margin),
            margin: margin, under: anchor, on: screens()
        )
        anchorX = MenuBarDropdownMotion.anchorX(iconMidX: anchor.midX, sheetMinX: restingOrigin.x + margin, sheetWidth: sheet.width)
        pose = MenuBarDropdownMotion.enterStart(reduceMotion: reduceMotion())
        beginMotion(.entering)
    }

    /// Closing goes by way of going away, which takes a moment. Meanwhile the list is
    /// still open. A second reason to close in that time changes nothing.
    override func close(_ reason: CloseReason) {
        guard isOpen, phase != .leaving else {
            return
        }
        if reason != .command, reason != .toggledOff {
            clickedAwayAt = now()
        }
        // The Mac going to sleep is no time for a flourish.
        guard reason != .sleep else {
            closeAtOnce(reason)
            return
        }
        leavingReason = reason
        beginMotion(.leaving)
    }

    /// Closes the list this instant: when what was chosen in it happens in the menu
    /// bar next, and nothing of the list should be in the way of it.
    func closeAtOnce(_ reason: CloseReason) {
        guard isOpen else {
            return
        }
        endMotion()
        phase = .hidden
        leavingReason = nil
        super.close(reason)
        // Off screen now. Its size and place are put back, so that nothing of the
        // going-away is on it the next time, and it is left clear until then.
        pose = MenuBarDropdownMotion.shown
        apply(pose)
        panel?.alphaValue = 0
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        // On its way out the list takes its keys and does nothing with them.
        guard phase != .leaving else {
            return MenuBarDropdownModel.command(for: event) != nil
        }
        guard let command = MenuBarDropdownModel.command(for: event) else {
            return false
        }
        model.perform(command)
        return true
    }

    // MARK: - Coming and going

    /// Starts the list coming in or going away from however it is drawn now.
    private func beginMotion(_ direction: MenuBarDropdownMotion.Direction) {
        endMotion()
        let run = motion
        let start = pose
        let reduce = reduceMotion()
        phase = direction == .entering ? .entering : .leaving
        framesDrawn = 0
        apply(pose)
        var began: TimeInterval?
        stopFrames = everyFrame { [weak self] time in
            guard let self, run == self.motion else {
                return
            }
            let first = began ?? time
            began = first
            let step = MenuBarDropdownMotion.pose(direction, from: start, elapsed: time - first, reduceMotion: reduce)
            self.pose = step.pose
            self.apply(step.pose)
            self.framesDrawn += 1
            if step.isDone {
                self.finishMotion(direction)
            }
        }
        // Should no frame ever come, the list must not stay half-way: invisible with
        // the keyboard, or visible after it was closed.
        let longest = max(MenuBarDropdownMotion.enterDuration, MenuBarDropdownMotion.leaveDuration)
        after(longest + 0.25) { [weak self] in
            guard let self, run == self.motion else {
                return
            }
            self.finishMotion(direction)
        }
    }

    private func finishMotion(_ direction: MenuBarDropdownMotion.Direction) {
        switch direction {
        case .entering:
            endMotion()
            phase = .shown
            pose = MenuBarDropdownMotion.shown
            apply(pose)
            if let panel {
                if panel.hasShadow {
                    panel.invalidateShadow()
                }
                // Whether the frames came, and how many: none means it was put
                // there in one go by the deadline.
                NSLog("Cutter: %@ came in over %d frame(s)", name, framesDrawn)
            }
        case .leaving:
            closeAtOnce(leavingReason ?? .command)
        }
    }

    /// Stops whatever motion is under way where it is.
    private func endMotion() {
        motion += 1
        stopFrames?()
        stopFrames = nil
    }

    private func apply(_ pose: MenuBarDropdownMotion.Pose) {
        if let panel {
            Self.draw(pose, on: panel, restingAt: restingOrigin, anchorX: anchorX)
        }
    }

    /// Draws the sheet the way a pose says. Its fading is the window's own, and so
    /// is its rising and dropping: the glass goes with the window. Its size is the
    /// sheet's layer's, about the point on its top edge under the icon. The sheet
    /// only ever gets smaller than it is, towards that point, so it stays inside the
    /// clear margin the window keeps around it.
    static func draw(_ pose: MenuBarDropdownMotion.Pose, on panel: NSPanel, restingAt origin: CGPoint, anchorX: CGFloat) {
        panel.alphaValue = pose.opacity
        // To the half point: a whole pixel where a point is two pixels across.
        panel.setFrameOrigin(CGPoint(x: origin.x, y: origin.y + (pose.lift * 2).rounded() / 2))
        guard let sheet = (panel.contentView as? ScreenshotPanelSurface)?.sheet, let layer = sheet.layer else {
            return
        }
        let top = sheet.isFlipped ? 0 : sheet.bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform(
            scale: pose.scale, about: CGPoint(x: anchorX, y: top), in: sheet.bounds.size, anchorPoint: layer.anchorPoint
        )
        CATransaction.commit()
    }

    /// The transform that sizes a layer about a point of its own, given in the
    /// layer's coordinates. A layer is sized about its anchor point, so the layer is
    /// moved to bring the wanted point there, sized, and moved back.
    static func transform(scale: CGFloat, about point: CGPoint, in size: CGSize, anchorPoint: CGPoint) -> CATransform3D {
        guard scale != 1 else {
            return CATransform3DIdentity
        }
        let dx = point.x - anchorPoint.x * size.width
        let dy = point.y - anchorPoint.y * size.height
        var transform = CATransform3DMakeTranslation(dx, dy, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -dx, -dy, 0)
    }

    /// A timer for the frames, as often as the fastest of a Mac's own displays draws.
    /// It runs for a third of a second at most, and also while a menu or a drag has
    /// the run loop.
    static func frameTimer(_ frame: @escaping (TimeInterval) -> Void) -> () -> Void {
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            frame(CACurrentMediaTime())
        }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }

    /// The list's panel may reach up under the menu bar. Its window is larger than
    /// the sheet by a clear margin all round, and the sheet hangs just under the menu
    /// bar, so the margin above it lies over the bar. AppKit would push an ordinary
    /// panel down until all of it is below the bar, which leaves the sheet hanging a
    /// margin's height too low.
    override func makeBarePanel(contentRect: NSRect) -> KeyPanel {
        MenuBarDropdownPanel(contentRect: contentRect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    }

    override func makePanel() -> KeyPanel {
        let panel = super.makePanel()
        // Clear until it is asked for, so that it is never seen where it is not meant
        // to be. Its own motion is all the motion there is: the system adds none.
        panel.alphaValue = 0
        // The sheet is sized through its layer.
        (panel.contentView as? ScreenshotPanelSurface)?.sheet.wantsLayer = true
        return panel
    }

    override func makeContent() -> (view: NSView, size: CGSize) {
        (NSHostingView(rootView: MenuBarDropdownView(model: model)), MenuBarDropdownView.size)
    }

    /// What the list hangs under: Cutter's icon on the display the pointer is on. Every
    /// display's menu bar has the icon, and macOS reports one of them; on another
    /// display the list hangs under the pointer, which is on the icon that was clicked.
    private func anchor() -> CGRect {
        let pointer = pointer()
        let screens = screens()
        let icon = anchorFrame()
        guard let screen = screens.first(where: { $0.frame.contains(pointer) }), screen.hasInMenuBar(pointer) else {
            return icon ?? CGRect(x: pointer.x - 12, y: pointer.y, width: 24, height: 0)
        }
        if let icon, screen.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) {
            return icon
        }
        let bar = MenuBarCleanupGeometry.menuBarRect(frame: screen.frame, height: screen.menuBarHeight)
        return CGRect(x: pointer.x - 12, y: bar.minY, width: 24, height: bar.height)
    }

    /// Where the panel's window goes so that its sheet hangs just under the menu bar,
    /// centred under the icon and kept on the icon's display. The window is larger
    /// than the sheet by a clear margin all round.
    static func origin(forPanelOfSize size: CGSize, margin: CGFloat, under anchor: CGRect, on screens: [MenuBarScreen]) -> CGPoint {
        let sheet = MenuBarCleanupGeometry.dropdownSheet(
            size: CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin),
            under: anchor, on: screens, gap: gap
        )
        return CGPoint(x: sheet.minX - margin, y: sheet.minY - margin)
    }
}

/// The list's panel. It stays where it is put, also when that is partly under the
/// menu bar: see `MenuBarDropdownController.makePanel()`.
final class MenuBarDropdownPanel: KeyPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
