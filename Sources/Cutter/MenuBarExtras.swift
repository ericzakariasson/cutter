import AppKit
import ApplicationServices
import CutterCore

/// Another app's icon in the menu bar, as far as Cutter's list of hidden icons needs it.
///
/// Read through Accessibility, which Cutter has for moving windows. What is read stays in
/// memory for as long as the list is open: nothing about another app's icon is logged
/// or saved, not its name, its title or its place.
struct OtherMenuBarItem: Identifiable {
    typealias Section = MenuBarCleanupGeometry.HiddenKind

    let id: String
    let pid: pid_t
    /// What the row says: what the item calls itself where it does, else its app's
    /// name. See `MenuBarItemLabel`.
    let title: String
    /// The app's name, where the title says something else.
    let detail: String?
    /// A count or a lone dot the item shows in the menu bar, for the end of the row.
    var badge: String?
    let icon: NSImage?
    /// Where the item is along the menu bar, in the same x as Cutter's own items.
    let frame: CGRect
    var section = Section.hidden
    /// The item itself, to press. Nil in tests and drawings.
    var element: AXUIElement?

    var label: MenuBarItemLabel {
        MenuBarItemLabel(title: title, detail: detail, badge: badge)
    }
}

extension OtherMenuBarItem {
    /// An item labelled from what it says of itself and what its app is called.
    init(
        id: String, pid: pid_t, label: MenuBarItemLabel, icon: NSImage?, frame: CGRect,
        section: Section = .hidden, element: AXUIElement? = nil
    ) {
        self.init(
            id: id, pid: pid, title: label.title, detail: label.detail, badge: label.badge,
            icon: icon, frame: frame, section: section, element: element
        )
    }
}

/// What one look at the menu bar through Accessibility found.
struct MenuBarScan {
    /// Every other app's items that say where they are. Not all of them are icons in
    /// the menu bar; see `MenuBarCleanupGeometry.hiddenKind`.
    var items: [OtherMenuBarItem] = []
    /// Where Accessibility has Cutter's own items, which are the ones to compare with:
    /// they are reported for the same menu bar as the others.
    var own: [MenuBarItem: CGRect] = [:]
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

    /// Every other app's menu bar items that say where they are, and Cutter's own. The
    /// apps are listed here, on the calling thread; they are asked for their items on
    /// a queue of its own, and the answer comes back on the main thread. The main
    /// thread must be free meanwhile: Cutter answers for its own items there.
    static func scan(then completion: @escaping (MenuBarScan) -> Void) {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != own && $0.processIdentifier > 0 }
            .map { App(pid: $0.processIdentifier, name: $0.localizedName ?? "", icon: $0.icon) }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            var found = MenuBarScan()
            found.items = apps.flatMap { items(of: $0, top: top) }
            found.own = ownItems(pid: own, top: top)
            DispatchQueue.main.async {
                completion(found)
            }
        }
    }

    /// Where Cutter's own items are, as Accessibility has them: found by what they
    /// are called.
    private static func ownItems(pid: pid_t, top: CGFloat) -> [MenuBarItem: CGRect] {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, patience)
        guard let bar = value(application, "AXExtrasMenuBar"),
              let children = value(bar as! AXUIElement, kAXChildrenAttribute as String) as? [AXUIElement]
        else {
            return [:]
        }
        var frames: [MenuBarItem: CGRect] = [:]
        for element in children {
            guard let label = value(element, kAXDescriptionAttribute as String) as? String,
                  let item = MenuBarItem.allCases.first(where: { $0.accessibilityLabel == label }),
                  let frame = frame(of: element, top: top)
            else {
                continue
            }
            frames[item] = frame
        }
        return frames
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
            let label = MenuBarItemLabel(
                title: value(element, kAXTitleAttribute as String) as? String,
                description: value(element, kAXDescriptionAttribute as String) as? String,
                appName: app.name
            )
            return OtherMenuBarItem(
                id: "\(app.pid)-\(index)", pid: app.pid, label: label, icon: app.icon, frame: frame, element: element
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
