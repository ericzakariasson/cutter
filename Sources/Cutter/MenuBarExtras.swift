import AppKit
import ApplicationServices
import CutterCore

/// Another app's icon in the menu bar, as far as Cutter's list of hidden icons needs it.
///
/// Read through Accessibility, which Cutter has for moving windows. What is read stays in
/// memory for as long as the list is open: nothing about another app's icon is logged
/// or saved, not its name, its title or its place.
struct OtherMenuBarItem: Identifiable {
    enum Section: Equatable {
        /// Left of the divider.
        case hidden
        /// Left of the always-hidden divider too.
        case alwaysHidden
        /// Right of the divider, but under a camera housing.
        case behindHousing
    }

    let id: String
    let pid: pid_t
    /// What the row says: the item's own title where it has one, else its app's name.
    let title: String
    /// The app's name, where the title says something else.
    let detail: String?
    let icon: NSImage?
    /// Where the item is along the menu bar, in the same x as Cutter's own items.
    let frame: CGRect
    var section = Section.hidden
    /// The item itself, to press. Nil in tests and drawings.
    var element: AXUIElement?
}

/// Reads the other apps' menu bar items, and presses one.
enum MenuBarExtrasScanner {
    /// An app that does not answer within this is left out: the list must not wait.
    static let patience: Float = 0.25
    /// How long a press may take. A press returns when the item's menu has closed again.
    static let pressPatience: Float = 6

    static var isAllowed: Bool {
        AXIsProcessTrusted()
    }

    private struct App {
        let pid: pid_t
        let name: String
        let icon: NSImage?
    }

    /// Every other app's menu bar items that say where they are. The apps are listed
    /// here, on the calling thread; they are asked for their items on a queue of its
    /// own, and the answer comes back on the main thread.
    static func scan(then completion: @escaping ([OtherMenuBarItem]) -> Void) {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != own && $0.processIdentifier > 0 }
            .map { App(pid: $0.processIdentifier, name: $0.localizedName ?? "", icon: $0.icon) }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            let found = apps.flatMap { items(of: $0, top: top) }
            DispatchQueue.main.async {
                completion(found)
            }
        }
    }

    private static func items(of app: App, top: CGFloat) -> [OtherMenuBarItem] {
        let application = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(application, patience)
        guard let bar = value(application, "AXExtrasMenuBar"),
              let children = value(bar as! AXUIElement, kAXChildrenAttribute as String) as? [AXUIElement]
        else {
            return []
        }
        return children.enumerated().compactMap { index, element in
            guard let frame = frame(of: element, top: top) else {
                return nil
            }
            let own = [kAXTitleAttribute as String, kAXDescriptionAttribute as String]
                .compactMap { value(element, $0) as? String }
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let title = own ?? app.name
            return OtherMenuBarItem(
                id: "\(app.pid)-\(index)",
                pid: app.pid,
                title: title.isEmpty ? "Menu bar item" : title,
                detail: own != nil && own != app.name && !app.name.isEmpty ? app.name : nil,
                icon: app.icon,
                frame: frame,
                element: element
            )
        }
    }

    /// Where an item is now, in AppKit's coordinates.
    static func frame(of element: AXUIElement) -> CGRect? {
        frame(of: element, top: NSScreen.screens.first?.frame.maxY ?? 0)
    }

    /// Accessibility counts y down from the top of the first display; AppKit counts it
    /// up from that display's bottom. x is the same in both.
    private static func frame(of element: AXUIElement, top: CGFloat) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = value(element, kAXPositionAttribute as String),
              let extent = value(element, kAXSizeAttribute as String),
              AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(x: point.x, y: top - point.y - size.height, width: size.width, height: size.height)
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }

    /// Presses the item, as a click on it would. Call it off the main thread: it comes
    /// back when the item's menu has closed, or after `pressPatience`. An item whose
    /// menu is still open then has been pressed all the same.
    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(element, pressPatience)
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }
}
