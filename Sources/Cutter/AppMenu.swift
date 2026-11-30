import ApplicationServices

/// Presses an item in another app's menu bar through Accessibility, as choosing it by
/// hand would.
///
/// The item is found by its mark: AppKit gives every menu item that does a standard
/// thing the name of that thing as its identifier (`paste:` for Edit > Paste,
/// `orderFrontCharacterPalette:` for Emoji & Symbols). So no title is read and the
/// language of the menus does not matter.
enum AppMenu {
    enum Answer: Equatable {
        case pressed
        /// Pressed, but the app took too long to say so. It counts as pressed: doing
        /// the same thing another way on top would do it twice.
        case pressedWithoutAnswer
        case notFound
        case disabled
        case failed(Int32)
    }

    /// Asks the app and waits for its answer, so keep it off the main thread.
    static func pressItem(marked identifier: String, in pid: pid_t) -> Answer {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)

        var value: AnyObject?
        let error = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value)
        guard error == .success, let menuBar = value, CFGetTypeID(menuBar) == AXUIElementGetTypeID() else {
            return .failed(error.rawValue)
        }
        var menus = children(of: menuBar as! AXUIElement)
        // The Edit menu is nearly always the fourth: Apple, the app, File, Edit.
        if menus.count > 3 {
            menus.insert(menus.remove(at: 3), at: 0)
        }
        for menu in menus {
            for list in children(of: menu) {
                for item in children(of: list) where self.identifier(of: item) == identifier {
                    return press(item)
                }
            }
        }
        return .notFound
    }

    private static func press(_ item: AXUIElement) -> Answer {
        var enabled: AnyObject?
        if AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabled) == .success,
           (enabled as? NSNumber)?.boolValue == false {
            return .disabled
        }
        switch AXUIElementPerformAction(item, kAXPressAction as CFString) {
        case .success: return .pressed
        case .cannotComplete: return .pressedWithoutAnswer
        case let error: return .failed(error.rawValue)
        }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
            return []
        }
        return (value as? [AXUIElement]) ?? []
    }

    private static func identifier(of element: AXUIElement) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, "AXIdentifier" as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}
