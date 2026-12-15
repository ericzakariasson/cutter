import AppKit
import ApplicationServices
import Carbon
import CutterCore

/// Pastes what is on the clipboard into the app in front, as Edit > Paste there would.
///
/// Two ways, tried in this order:
///
/// 1. **The app's own menu item.** Cutter finds Edit > Paste by the mark AppKit puts on
///    it (`paste:`) and presses it through Accessibility. This is the app pasting by
///    itself: it does not depend on the keyboard layout, on the language of the menus,
///    or on any key that happens to be held.
/// 2. **The keystroke.** In an app without such an item, or where it is switched off:
///    Command-V, sent with Command and nothing else.
///
/// Both take Accessibility access. Without it nothing is pasted; the entry is on the
/// clipboard all the same, for pasting by hand.
///
/// The log says which way was taken and names the app by its bundle identifier. It
/// says nothing about what was pasted.
final class ClipboardPaster {
    enum Route: String, Equatable {
        case cutterItself = "Cutter itself"
        case menuItem = "menu item"
        case keystroke
    }

    /// Everything this does to the system, replaceable in tests.
    struct Environment {
        var frontApp: () -> (pid: pid_t, bundleID: String?)? = ClipboardPaster.frontApp
        var ownPID: pid_t = ProcessInfo.processInfo.processIdentifier
        var isTrusted: () -> Bool = { AXIsProcessTrusted() }
        var pasteInCutter: () -> Void = { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
        var pressMenuItem: (pid_t) -> AppMenu.Answer = { AppMenu.pressItem(marked: ClipboardPaster.menuItemIdentifier, in: $0) }
        var postKeystroke: () -> Bool = ClipboardPaster.postKeystroke
        var log: (String) -> Void = { NSLog("Cutter: clipboard history: %@", $0) }
        /// Asking another app through Accessibility waits for its answer, so it is kept
        /// off the main thread.
        var inBackground: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
        var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    }

    /// The mark AppKit puts on the Paste menu item of every app.
    static let menuItemIdentifier = "paste:"

    var environment: Environment
    /// Called with the way that was taken, or nil when nothing was pasted. For tests.
    var onResult: ((Route?) -> Void)?

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    func paste() {
        guard let app = environment.frontApp() else {
            environment.log("not pasted: no app in front; the entry is on the clipboard")
            onResult?(nil)
            return
        }
        if app.pid == environment.ownPID {
            environment.pasteInCutter()
            finish(.cutterItself, "pasted in Cutter itself")
            return
        }
        // The bundle identifier says which app, and nothing about what is in it.
        let name = app.bundleID ?? "an app without an identifier"
        guard environment.isTrusted() else {
            environment.log("not pasted into \(name): no Accessibility access; the entry is on the clipboard")
            onResult?(nil)
            return
        }
        environment.inBackground { [environment] in
            let answer = environment.pressMenuItem(app.pid)
            environment.onMain { [weak self] in
                self?.menuAnswered(answer, in: name)
            }
        }
    }

    private func menuAnswered(_ answer: AppMenu.Answer, in name: String) {
        switch answer {
        case .pressed:
            finish(.menuItem, "pasted into \(name) by its Paste menu item")
            return
        case .pressedWithoutAnswer:
            // Not followed by the keystroke: that could paste twice.
            finish(.menuItem, "pasted into \(name) by its Paste menu item; the app had not answered in time")
            return
        case .notFound:
            environment.log("\(name) has no Paste menu item")
        case .disabled:
            environment.log("the Paste menu item of \(name) is switched off")
        case .failed(let code):
            environment.log("the menus of \(name) could not be read (Accessibility error \(code))")
        }
        if environment.postKeystroke() {
            finish(.keystroke, "sent Command-V to \(name)")
        } else {
            environment.log("not pasted into \(name): the keystroke could not be sent; the entry is on the clipboard")
            onResult?(nil)
        }
    }

    private func finish(_ route: Route, _ message: String) {
        environment.log(message)
        onResult?(route)
    }
}

// MARK: - The real thing

extension ClipboardPaster {
    static func frontApp() -> (pid: pid_t, bundleID: String?)? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return nil
        }
        return (app.processIdentifier, app.bundleIdentifier)
    }

    static func postKeystroke() -> Bool {
        guard let events = keystrokeEvents() else {
            return false
        }
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }

    /// The key going down and coming up, built and not sent.
    ///
    /// The events come from a source of their own, which knows nothing of the keys held
    /// on the keyboard, and carry exactly Command.
    static func keystrokeEvents(keyCode: UInt16 = pasteKeyCode()) -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else {
            return nil
        }
        var events: [CGEvent] = []
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: isDown) else {
                return nil
            }
            event.flags = .maskCommand
            events.append(event)
        }
        return events
    }

    /// The key that types V while Command is held on the keyboard layout in use. On
    /// most layouts that is the V key of a US keyboard; on some it is elsewhere.
    static func pasteKeyCode(
        character: (UInt16) -> String? = { KeyComboFormatter.layoutCharacter(for: $0, command: true) }
    ) -> UInt16 {
        if character(KeyCode.v)?.lowercased() == "v" {
            return KeyCode.v
        }
        return (0...50).first { character($0)?.lowercased() == "v" } ?? KeyCode.v
    }
}
