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
        var close: () -> Void = {}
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
            environment.close()
            environment.toggleInMenuBar()
        case .close:
            environment.close()
        }
    }

    /// Opens an item: the list goes, and the item is pressed where it is in the menu bar.
    func open(_ item: OtherMenuBarItem) {
        environment.close()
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
final class MenuBarDropdownController: KeyboardPanelController {
    /// A click on Cutter's icon while the list is open can reach Cutter twice: as
    /// something outside the list, which closes it, and as a click on the icon, which
    /// asks for the list. Asked this soon after such a close, it stays closed.
    static let reopenGuard: TimeInterval = 0.35
    /// The room between the menu bar and the list.
    static let gap: CGFloat = 4

    let model: MenuBarDropdownModel
    /// Where Cutter's icon is on screen.
    var anchorFrame: () -> CGRect? = { nil }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var screens: () -> [MenuBarScreen] = { MenuBarCleanupController.currentScreens() }
    var now: () -> Date = { Date() }
    private var closedByClickAt: Date?

    init(model: MenuBarDropdownModel = MenuBarDropdownModel()) {
        self.model = model
        super.init(name: "menu bar list")
        model.environment.close = { [weak self] in
            self?.close(.command)
        }
        onClose = { [weak self] reason in
            guard let self else {
                return
            }
            // Closed by its own keys or by the icon: the next click opens it at once.
            let byTheListItself = reason == .command || reason == .toggledOff
            self.closedByClickAt = byTheListItself ? nil : self.now()
            self.model.forget()
        }
    }

    override func toggle() {
        if !isOpen, let closedByClickAt, now().timeIntervalSince(closedByClickAt) < Self.reopenGuard {
            self.closedByClickAt = nil
            return
        }
        super.toggle()
    }

    override func open() {
        model.reload()
        present()
    }

    override func present() {
        super.present()
        guard let panel else {
            return
        }
        panel.setFrameOrigin(Self.origin(
            forPanelOfSize: panel.frame.size, margin: ScreenshotPanelSurface.margin, under: anchor(), on: screens()
        ))
    }

    /// The panel the other panels use, with one difference: it may reach up under the
    /// menu bar. Its window is larger than the sheet by a clear margin all round, and
    /// the sheet hangs just under the menu bar, so the margin above it lies over the
    /// bar. AppKit would push such a window down until all of it is below the bar,
    /// which leaves the sheet hanging a margin's height too low.
    override func makePanel() -> KeyPanel {
        let panel = super.makePanel()
        let hanging = MenuBarDropdownPanel(
            contentRect: panel.frame, styleMask: panel.styleMask, backing: .buffered, defer: true
        )
        hanging.isOpaque = panel.isOpaque
        hanging.backgroundColor = panel.backgroundColor
        hanging.hasShadow = panel.hasShadow
        hanging.isFloatingPanel = panel.isFloatingPanel
        hanging.level = panel.level
        hanging.hidesOnDeactivate = panel.hidesOnDeactivate
        hanging.becomesKeyOnlyIfNeeded = panel.becomesKeyOnlyIfNeeded
        hanging.isMovableByWindowBackground = panel.isMovableByWindowBackground
        hanging.isReleasedWhenClosed = panel.isReleasedWhenClosed
        hanging.animationBehavior = panel.animationBehavior
        hanging.collectionBehavior = panel.collectionBehavior
        hanging.delegate = panel.delegate
        hanging.onCancel = panel.onCancel
        hanging.onKeyDown = panel.onKeyDown
        let surface = panel.contentView
        panel.contentView = nil
        hanging.contentView = surface
        return hanging
    }

    override func makeContent() -> (view: NSView, size: CGSize) {
        (NSHostingView(rootView: MenuBarDropdownView(model: model)), MenuBarDropdownView.size)
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard let command = MenuBarDropdownModel.command(for: event) else {
            return false
        }
        model.perform(command)
        return true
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
