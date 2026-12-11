import Foundation

/// Everything Cutter does on a shortcut: the placements and moves of the focused window,
/// showing the recent screenshots, opening the emoji picker, showing what was copied,
/// reading the text of a part of the screen, capturing a part of it to mark up, and
/// showing or hiding the menu bar icons that are kept out of the way.
///
/// To add a placement: add a case, give it a `title`, and return its `UnitRect` from `behavior`.
/// The settings window, the menu and the shortcut storage pick it up from `allCases`, in
/// this order. The raw value is the persistence key, so do not rename existing cases.
public enum WindowAction: String, CaseIterable, Codable, Sendable {
    case maximize
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case previousDisplay
    case nextDisplay
    case toggleFullScreen
    case recentScreenshots
    case emojiAndSymbols
    case clipboardHistory
    case ocrScreenRegion
    case captureAndMarkUp
    case toggleHiddenMenuBarIcons

    public enum Behavior: Equatable, Sendable {
        /// Move and resize the window to this part of its screen's visible area.
        case place(UnitRect)
        /// Move the window to another display, keeping its place within the visible area.
        case moveToDisplay(DisplayDirection)
        /// Enter or leave native macOS full screen.
        case toggleFullScreen
        /// Show the panel with the most recent screenshots.
        case showRecentScreenshots
        /// Open the macOS emoji picker (Emoji & Symbols) in the app in front.
        case showEmojiAndSymbols
        /// Show the panel with what was copied lately.
        case showClipboardHistory
        /// Let the user select a part of the screen, and copy the text that is in it.
        case copyTextFromScreenRegion
        /// Let the user select a part of the screen, save it as a screenshot, and open
        /// it for marking up.
        case captureAndMarkUp
        /// Show the menu bar icons that are left of Cutter's divider, or hide them again.
        case toggleHiddenMenuBarIcons
    }

    public var title: String {
        switch self {
        case .maximize: return "Maximize"
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .previousDisplay: return "Move to Previous Display"
        case .nextDisplay: return "Move to Next Display"
        case .toggleFullScreen: return "Toggle Full Screen"
        case .recentScreenshots: return "Show Recent Screenshots"
        // The name macOS gives it in its Input menu; the Edit menu says "Emoji & Symbols".
        case .emojiAndSymbols: return "Show Emoji & Symbols"
        case .clipboardHistory: return "Show Clipboard History"
        case .ocrScreenRegion: return "Copy Text from Screen Region"
        case .captureAndMarkUp: return "Capture and Mark Up"
        case .toggleHiddenMenuBarIcons: return "Toggle Hidden Menu Bar Icons"
        }
    }

    public var behavior: Behavior {
        switch self {
        case .maximize: return .place(UnitRect(x: 0, y: 0, width: 1, height: 1))
        case .leftHalf: return .place(UnitRect(x: 0, y: 0, width: 0.5, height: 1))
        case .rightHalf: return .place(UnitRect(x: 0.5, y: 0, width: 0.5, height: 1))
        case .topHalf: return .place(UnitRect(x: 0, y: 0, width: 1, height: 0.5))
        case .bottomHalf: return .place(UnitRect(x: 0, y: 0.5, width: 1, height: 0.5))
        case .topLeft: return .place(UnitRect(x: 0, y: 0, width: 0.5, height: 0.5))
        case .topRight: return .place(UnitRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        case .bottomLeft: return .place(UnitRect(x: 0, y: 0.5, width: 0.5, height: 0.5))
        case .bottomRight: return .place(UnitRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        case .previousDisplay: return .moveToDisplay(.previous)
        case .nextDisplay: return .moveToDisplay(.next)
        case .toggleFullScreen: return .toggleFullScreen
        case .recentScreenshots: return .showRecentScreenshots
        case .emojiAndSymbols: return .showEmojiAndSymbols
        case .clipboardHistory: return .showClipboardHistory
        case .ocrScreenRegion: return .copyTextFromScreenRegion
        case .captureAndMarkUp: return .captureAndMarkUp
        case .toggleHiddenMenuBarIcons: return .toggleHiddenMenuBarIcons
        }
    }

    /// Whether the action controls another app's window, which takes Accessibility access.
    /// Showing the screenshots does not. Neither does the emoji picker: it has a way
    /// that works without, and uses the better one when access is there. The clipboard
    /// history shows without it too; only pasting from it into another app takes it.
    /// The two captures are macOS's own screenshot tool at work, which asks for what
    /// it needs itself. The menu bar icons are hidden by an item of Cutter's own.
    public var needsAccessibility: Bool {
        switch behavior {
        case .showRecentScreenshots, .showEmojiAndSymbols, .showClipboardHistory, .copyTextFromScreenRegion, .captureAndMarkUp,
             .toggleHiddenMenuBarIcons:
            return false
        case .place, .moveToDisplay, .toggleFullScreen:
            return true
        }
    }

    /// Whether the action needs a second display to do anything.
    public var movesBetweenDisplays: Bool {
        if case .moveToDisplay = behavior {
            return true
        }
        return false
    }
}

/// Which way to step through the displays. See `ScreenLayout.displayOrder`.
public enum DisplayDirection: Equatable, Sendable {
    case previous
    case next
}

/// A rectangle in fractions of a screen's visible area. The origin is the top-left corner.
public struct UnitRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
