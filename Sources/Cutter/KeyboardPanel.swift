import AppKit

/// A panel that takes the keyboard without making Cutter the active app, the way
/// Spotlight does: the app the user was in stays frontmost and gets the keyboard back
/// when the panel closes.
final class KeyPanel: NSPanel {
    /// Gets every key press first; returns whether it used it.
    var onKeyDown: ((NSEvent) -> Bool)?
    var onCancel: (() -> Void)?
    /// Sees the main mouse button go down, move and come up in the panel, before the
    /// panel's views do. It only looks: the views get the same events afterwards.
    var onMouse: ((NSEvent) -> Void)?
    /// For tests, which cannot put the panel on screen.
    var holdsKeyboardOverride: Bool?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The panel acts on keys only while it is visibly open and has the keyboard. A
    /// hidden panel must never use or stop a key press.
    var holdsKeyboard: Bool {
        holdsKeyboardOverride ?? (isVisible && isKeyWindow)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, holdsKeyboard, onKeyDown?(event) == true {
            return
        }
        if event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .leftMouseUp {
            onMouse?(event)
        }
        super.sendEvent(event)
    }

    /// Key presses with ⌘ come here before anything else sees them. While the panel is
    /// open it uses its own and stops the rest: they would otherwise go on to Cutter's
    /// menu, and ⌘Q, meant for the app the user is looking at, would quit Cutter.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard holdsKeyboard else {
            return super.performKeyEquivalent(with: event)
        }
        if event.type == .keyDown {
            _ = onKeyDown?(event)
        }
        return true
    }

    /// Escape arrives here as well when a view declines it.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Shows and hides a panel that holds the keyboard while it is open: the recent
/// screenshots, the clipboard history.
///
/// Such a panel holds the keyboard without Cutter being the active app, so the rule
/// here is to let go at the first sign that the user's attention is elsewhere. It closes
/// when it loses the keyboard for any reason, on a click anywhere else, when another app
/// comes forward, and when the Mac sleeps. It never takes the keyboard back by itself
/// and never makes Cutter the active app.
///
/// A panel can also be set aside: taken off the screen for something that is under way
/// and whose end decides whether it comes back, a drag out of it for one. A panel set
/// aside is not open. It holds no keyboard and watches for nothing, and it comes back
/// only when told to.
///
/// A subclass supplies what is in the panel and what its keys do.
class KeyboardPanelController: NSObject, NSWindowDelegate {
    enum CloseReason: String {
        /// Escape, ⌘W, or after the panel's own actions.
        case command
        /// The panel's own shortcut or menu item, used while it is open.
        case toggledOff
        case lostKeyboard
        case clickElsewhere
        case otherAppCameForward
        case cutterDeactivated
        case dragEnded
        case slowLoading
        case sleep
    }

    /// What the log calls the panel, for example "screenshots panel".
    let name: String
    /// Called after each close, with why. For tests and the log.
    var onClose: ((CloseReason) -> Void)?
    /// Tests turn this off: a real click or app switch on the Mac running them must not
    /// decide their outcome.
    var listensToTheSystem = true
    /// Tests turn this off too: they follow what the panel does without one on screen.
    var putsThePanelOnScreen = true

    private(set) var isOpen = false
    /// Off the screen for now, to come back or to stay away. Never true while open.
    private(set) var isSetAside = false
    private(set) var panel: KeyPanel?
    private var clickMonitor: Any?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(name: String) {
        self.name = name
        super.init()
    }

    // MARK: - For subclasses

    /// The view shown in the panel and its size. Asked for once.
    func makeContent() -> (view: NSView, size: CGSize) {
        (NSView(), CGSize(width: 400, height: 300))
    }

    /// A key was pressed while the panel is open. Returns whether the panel used it.
    func handleKey(_ event: NSEvent) -> Bool {
        false
    }

    /// The main mouse button went down, moved or came up in the open panel. The panel's
    /// views get the event as well.
    func handleMouse(_ event: NSEvent) {}

    /// Brings the panel up. A subclass prepares what it shows and calls `present()`.
    func open() {
        present()
    }

    /// The panel has just opened, or is about to be watched afresh.
    func sessionDidBegin() {}

    /// The panel has closed, or is about to be watched afresh. Called more than once.
    func sessionDidEnd() {}

    // MARK: - Showing and hiding

    /// The shortcut and the menu item both come here: show the panel, or close it when
    /// it is already up.
    func toggle() {
        if isOpen {
            close(.toggledOff)
        } else {
            open()
        }
    }

    /// The screen on which the panel opens. Subclasses can override this to follow the
    /// mouse pointer or focused window.
    func targetScreen() -> NSScreen? {
        NSScreen.main ?? NSScreen.screens.first
    }

    /// Puts the panel on screen with the keyboard and starts watching for every reason
    /// to close it.
    func present() {
        guard putsThePanelOnScreen else {
            beginSession()
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel

        if let screen = targetScreen() {
            let visible = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(
                x: (visible.midX - size.width / 2).rounded(),
                y: (visible.minY + (visible.height - size.height) * 0.6).rounded()
            ))
        }
        panel.makeKeyAndOrderFront(nil)
        if panel.hasShadow {
            // The shadow follows the sheet's shape, which is only known once it is on screen.
            panel.invalidateShadow()
        }
        // The log says when the panel had the keyboard and why it let go, and nothing
        // about what is in it.
        NSLog("Cutter: %@ opened%@", name, panel.isKeyWindow ? "" : " without the keyboard; the mouse still works in it")
        beginSession()
    }

    /// Starts watching for every reason to close. Separate from `present()` so that
    /// tests can exercise the rules without putting a panel on screen.
    func beginSession() {
        endSession()
        // Opened afresh while set aside: whatever it was set aside for no longer decides.
        isSetAside = false
        isOpen = true
        sessionDidBegin()

        guard listensToTheSystem else {
            return
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.close(.clickElsewhere)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.appCameForward(processIdentifier: app?.processIdentifier)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name) { [weak self] _ in
                self?.close(.sleep)
            }
        }
        observe(.default, NSApplication.didResignActiveNotification) { [weak self] _ in
            self?.close(.cutterDeactivated)
        }
    }

    /// Hides the panel and stops everything that was watching for it. Safe to call at
    /// any time and more than once.
    func close(_ reason: CloseReason) {
        guard isOpen else {
            return
        }
        endSession()
        if let panel {
            panel.orderOut(nil)
            giveBackTheKeyboard(after: panel)
            NSLog("Cutter: %@ closed (%@)", name, reason.rawValue)
        }
        onClose?(reason)
    }

    // MARK: - Setting aside

    /// Takes the open panel off the screen at once, for something whose end decides
    /// whether it comes back. From here on it is not open: it has given up the keyboard
    /// and watches for nothing.
    ///
    /// Cutter is left as it is. If it is the active app it steps back only once the
    /// panel is known to stay away, since hiding an app in the middle of its own drag is
    /// not something to try out on the user.
    func setAside() {
        guard isOpen else {
            return
        }
        endSession()
        isSetAside = true
        if let panel {
            panel.orderOut(nil)
            NSLog("Cutter: %@ set aside", name)
        }
    }

    /// Puts a panel that was set aside back where it was, with the keyboard, as it was:
    /// nothing in it is read again or moved.
    func comeBack() {
        guard isSetAside else {
            return
        }
        isSetAside = false
        if putsThePanelOnScreen, let panel {
            panel.makeKeyAndOrderFront(nil)
            if panel.hasShadow {
                panel.invalidateShadow()
            }
            NSLog("Cutter: %@ back%@", name, panel.isKeyWindow ? "" : " without the keyboard; the mouse still works in it")
        }
        beginSession()
    }

    /// A panel that was set aside stays away: it is closed, as after Escape.
    func stayAway(_ reason: CloseReason) {
        guard isSetAside else {
            return
        }
        isSetAside = false
        if let panel {
            giveBackTheKeyboard(after: panel)
            NSLog("Cutter: %@ closed (%@)", name, reason.rawValue)
        }
        onClose?(reason)
    }

    // MARK: - Reasons to close

    func windowDidResignKey(_ notification: Notification) {
        if isOpen, panel != nil {
            // What has the keyboard now, for the log: the kind of window if it is one of
            // Cutter's, never a title, and nothing about other apps.
            let app = NSApplication.shared
            let taker = app.keyWindow.map { String(describing: type(of: $0)) } ?? "none of Cutter's windows"
            NSLog("Cutter: %@ lost the keyboard to %@ (Cutter in front: %@)", name, taker, app.isActive ? "yes" : "no")
        }
        close(.lostKeyboard)
    }

    func appCameForward(processIdentifier: pid_t?) {
        if processIdentifier != ProcessInfo.processInfo.processIdentifier {
            close(.otherAppCameForward)
        }
    }

    // MARK: - Plumbing

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping (Notification) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: handler)))
    }

    private func endSession() {
        isOpen = false
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        sessionDidEnd()
    }

    /// Hiding the panel gives the keyboard back to the app in front. This checks the two
    /// ways that could fail to be true and puts them right or on record.
    private func giveBackTheKeyboard(after panel: NSPanel) {
        if panel.isKeyWindow {
            NSLog("Cutter: the %@ is hidden but still marked as holding the keyboard", name)
        }
        // Cutter does not make itself active for the panel. If it is active all the same
        // and has no other window to type into, it steps back for the app behind it.
        let hasAnotherWindowToTypeIn = NSApp.windows.contains { $0 !== panel && $0.isVisible && $0.canBecomeKey }
        if NSApp.isActive, !hasAnotherWindowToTypeIn {
            NSApp.hide(nil)
        }
    }

    /// Builds the panel without showing it.
    func makePanel() -> KeyPanel {
        let content = makeContent()
        let surface = ScreenshotPanelSurface(content: content.view, contentSize: content.size)
        // A click in the clear margin around the sheet is a click beside the panel.
        surface.onClickBeside = { [weak self] in
            self?.close(.clickElsewhere)
        }

        // No title bar and no window background: the surface is all there is to see.
        let panel = KeyPanel(
            contentRect: surface.frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = !ScreenshotPanelSurface.drawsItsOwnShadow
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        // The panel is there at once and gone at once: nothing fades or scales.
        panel.animationBehavior = .none
        // On whichever Space is in front, and over full-screen apps.
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.close(.command)
        }
        panel.onKeyDown = { [weak self] event in
            guard let self, self.isOpen else {
                return false
            }
            return self.handleKey(event)
        }
        panel.onMouse = { [weak self] event in
            guard let self, self.isOpen else {
                return
            }
            self.handleMouse(event)
        }
        panel.contentView = surface
        return panel
    }
}
