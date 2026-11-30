import AppKit
import Combine
import CutterCore

/// What the clipboard-history panel shows and what its keys do.
final class ClipboardPanelModel: ObservableObject {
    enum Move: Equatable {
        case up, down, first, last
    }

    enum Command: Equatable {
        case move(Move)
        /// Put the entry on the clipboard and paste it into the app in front.
        case paste
        /// Put the entry on the clipboard and leave the pasting to the user.
        case copy
        /// Take the entry out of the history.
        case remove
        /// Empty the history.
        case clear
        case close
    }

    /// What fills the panel.
    enum Content: Equatable {
        case list
        /// Allowed to read, and nothing copied yet.
        case empty
        /// macOS will ask before Cutter may read, and has not been made to ask yet.
        case needsToAsk
        /// macOS asks each time; the setting that ends that is in System Settings.
        case needsSetting
        case denied
    }

    /// Everything the model does to the world, replaceable in tests.
    struct Environment {
        var close: () -> Void = {}
        /// Pastes into the app in front, once the panel has let go of the keyboard.
        var pasteIntoFrontApp: () -> Void = {}
        var openPrivacySettings: () -> Void = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") {
                NSWorkspace.shared.open(url)
            }
        }
        /// Whether Cutter can paste into other apps, which takes Accessibility access.
        var canPaste: () -> Bool = { AXIsProcessTrusted() }
        /// On the next turn of the run loop, when the panel is gone.
        var afterClosing: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    }

    let recorder: ClipboardRecorder
    @Published var selectedID: ClipboardEntry.ID?
    var environment: Environment
    private var recorderChanges: AnyCancellable?

    init(recorder: ClipboardRecorder, environment: Environment = Environment()) {
        self.recorder = recorder
        self.environment = environment
        // What the recorder publishes, this publishes too, so that one model drives the view.
        recorderChanges = recorder.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var entries: [ClipboardEntry] {
        recorder.history.entries
    }

    var selectedEntry: ClipboardEntry? {
        entries.first { $0.id == selectedID }
    }

    var canPaste: Bool {
        environment.canPaste()
    }

    var content: Content {
        if !entries.isEmpty {
            return .list
        }
        switch recorder.access {
        case .allowed: return .empty
        case .asks(listed: false): return .needsToAsk
        case .asks(listed: true): return .needsSetting
        case .denied: return .denied
        }
    }

    /// The panel is about to open: the newest entry is the selected one. A copy made a
    /// moment ago, since the recorder last looked, is taken in first.
    func prepare() {
        recorder.refreshAccess()
        recorder.check()
        selectedID = entries.first?.id
    }

    func perform(_ command: Command) {
        switch command {
        case .move(let move):
            self.move(move)
        case .paste:
            switch content {
            case .list:
                if let entry = selectedEntry {
                    paste(entry)
                }
            case .needsToAsk:
                askMacOS()
            case .needsSetting, .denied:
                openPrivacySettings()
            case .empty:
                break
            }
        case .copy:
            if let entry = selectedEntry {
                copy(entry)
            }
        case .remove:
            removeSelected()
        case .clear:
            recorder.clear()
            selectedID = nil
        case .close:
            environment.close()
        }
    }

    /// Puts the entry on the clipboard, gives the keyboard back, and pastes. In that
    /// order: the app in front can only take the paste once the panel has let go.
    func paste(_ entry: ClipboardEntry) {
        recorder.put(entry)
        environment.close()
        environment.pasteIntoFrontApp()
    }

    func copy(_ entry: ClipboardEntry) {
        recorder.put(entry)
        environment.close()
    }

    /// The panel closes first: the question macOS puts up takes the keyboard.
    func askMacOS() {
        environment.close()
        environment.afterClosing { [recorder] in
            recorder.askMacOS()
        }
    }

    func openPrivacySettings() {
        environment.close()
        environment.openPrivacySettings()
    }

    private func move(_ move: Move) {
        guard !entries.isEmpty else {
            selectedID = nil
            return
        }
        let current = entries.firstIndex { $0.id == selectedID }
        let index: Int
        switch move {
        case .up: index = max((current ?? 0) - 1, 0)
        case .down: index = min((current ?? -1) + 1, entries.count - 1)
        case .first: index = 0
        case .last: index = entries.count - 1
        }
        selectedID = entries[index].id
    }

    /// After a removal the entry that takes its place is selected, so that several can
    /// be removed in a row.
    private func removeSelected() {
        guard let index = entries.firstIndex(where: { $0.id == selectedID }) else {
            return
        }
        recorder.remove(entries[index].id)
        selectedID = entries.isEmpty ? nil : entries[min(index, entries.count - 1)].id
    }

    /// What a key press in the panel means, or nil when the panel has no use for it.
    static func command(for event: NSEvent) -> Command? {
        guard event.type == .keyDown else {
            return nil
        }
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        switch (modifiers, event.keyCode) {
        case ([], KeyCode.upArrow): return .move(.up)
        case ([], KeyCode.downArrow): return .move(.down)
        case ([], KeyCode.home), ([.command], KeyCode.upArrow): return .move(.first)
        case ([], KeyCode.end), ([.command], KeyCode.downArrow): return .move(.last)
        case ([], KeyCode.returnKey), ([], KeyCode.keypadEnter): return .paste
        case ([], KeyCode.delete), ([], KeyCode.forwardDelete): return .remove
        case ([.command, .shift], KeyCode.delete): return .clear
        case ([], KeyCode.escape): return .close
        default: break
        }
        guard modifiers == [.command] else {
            return nil
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": return .copy
        case "w": return .close
        default: return nil
        }
    }
}
