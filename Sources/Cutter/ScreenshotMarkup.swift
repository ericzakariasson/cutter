import AppKit
import CutterCore
import ImageIO
import UniformTypeIdentifiers

/// Opens a screenshot in macOS's own Markup editor, the one the system uses for the
/// screenshot thumbnail, Quick Look and Mail: draw, shapes, arrows, text, crop. When the
/// editing is done, the edited picture replaces the file.
///
/// Markup is an editing extension that works on a picture shown in a window of the app
/// that asks for it. So this shows the screenshot in a window of Cutter's and hands that
/// to Markup. The window also offers Markup again and Preview, in case the editor does
/// not come up, and says so in words when an edit could not be saved.
///
/// Done and Cancel are the editor's own buttons, in the editor's own windows; Cutter
/// cannot add one. So "done, and copy it" is Done with ⇧ held: the edit is saved, the
/// saved picture goes on the clipboard, and nothing of Cutter's comes back, so the app
/// the user came from is ready for a paste. The window's Done & Copy button does the
/// same for the picture as the file has it, whenever the editor is not up.
///
/// The editor is never opened by a test: it would take the keyboard. What is tested is
/// what happens to the file with what the editor returns.
final class ScreenshotMarkupController: NSObject, NSSharingServiceDelegate, NSWindowDelegate {
    static let serviceName = NSSharingService.Name("com.apple.MarkupUI.Markup")
    /// How long the picture window waits for the editor to leave the screen after Done
    /// or Cancel before it closes regardless.
    static let editorPatience: TimeInterval = 1.5

    /// Called with the file after an edited picture has replaced it.
    var onSaved: ((URL) -> Void)?
    /// Called with the file once the window is gone after Done, Cancel or Close, for
    /// going back to where the edit began. Not called when the picture went to Preview.
    var onClosed: ((URL) -> Void)?

    /// The windows the editor still has on screen. The editor shows itself in windows
    /// that belong to Cutter's process; by default these are the ones that came up after
    /// it was asked for. Tests put their own answer here.
    lazy var editorWindows: () -> [NSWindow] = { [weak self] in
        self?.windowsThatCameWithTheEditor() ?? []
    }
    var now: () -> Date = { Date() }
    /// Puts the saved picture on the clipboard.
    var copy: (URL) -> Void = { ScreenshotClipboard.copy($0) }
    /// Whether ⇧ is held, asked at the moment the editor says it is done.
    var isShiftHeld: () -> Bool = { NSEvent.modifierFlags.contains(.shift) }
    /// What the window says in words, when there is something to say: an edit that
    /// could not be saved, an editor that did not open.
    private(set) var notice: String?

    private var window: MarkupPictureWindow?
    private var imageView: NSImageView?
    private var noticeLabel: NSTextField?
    private var file: URL?
    private var service: NSSharingService?
    /// Whether closing the window leads back to where the edit began.
    private var goesBackOnClose = true
    /// Whether the picture was copied when the edit was saved. Then nothing comes back
    /// when the window closes.
    private var copiedOnDone = false
    /// Cutter's windows that were on screen before the editor was asked for. Nil until
    /// it has been asked for.
    private var windowsBeforeTheEditor: Set<ObjectIdentifier>?
    private var endingBegan: Date?
    private var endingTimer: Timer?

    static var isAvailable: Bool {
        NSSharingService(named: serviceName) != nil
    }

    /// Shows the picture and starts Markup on it.
    func edit(_ file: URL) {
        guard let image = NSImage(contentsOf: file) else {
            NSLog("Cutter: markup: the picture could not be read; opening it in its app instead")
            NSWorkspace.shared.open(file)
            return
        }
        let window = begin(with: file, showing: image)
        // Markup needs the keyboard and a frontmost window, so here Cutter does come forward.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSLog("Cutter: markup: window opened")

        // Started on the next turn of the run loop, when the window is really on screen
        // and Markup can be told where the picture is.
        DispatchQueue.main.async { [weak self] in
            self?.startMarkup()
        }
    }

    /// Builds the window for a picture and remembers what is being edited, without
    /// showing anything.
    func begin(with file: URL, showing image: NSImage) -> MarkupPictureWindow {
        // A window still up from an earlier edit gives way to this one.
        closeWindow(goingBack: false)
        self.file = file
        goesBackOnClose = true
        copiedOnDone = false
        notice = nil
        let window = makeWindow(for: image)
        self.window = window
        return window
    }

    /// Hands the picture to Preview. The window goes, and nothing comes back in its place.
    func leaveForPreview(open: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        guard let file else {
            return
        }
        NSLog("Cutter: markup: handed to Preview")
        open(file)
        closeWindow(goingBack: false)
    }

    @objc private func startMarkup() {
        guard let file, window != nil else {
            return
        }
        guard let service = NSSharingService(named: Self.serviceName),
              let provider = NSItemProvider(contentsOf: file)
        else {
            NSLog("Cutter: markup: the Markup editor is not available on this Mac")
            show(notice: "The Markup editor is not available on this Mac. Open in Preview edits the picture there.")
            return
        }
        show(notice: nil)
        service.delegate = self
        self.service = service
        windowsBeforeTheEditor = Set(NSApplication.shared.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        // The editor is asked whatever it answers here; the answer is for the log.
        NSLog(
            "Cutter: markup: editor asked for (says it can: %@, Cutter in front: %@, window has the keyboard: %@)",
            service.canPerform(withItems: [provider]) ? "yes" : "no",
            NSApp.isActive ? "yes" : "no",
            window?.isKeyWindow == true ? "yes" : "no"
        )
        service.perform(withItems: [provider])
    }

    @objc private func openInPreview() {
        leaveForPreview()
    }

    @objc private func closeFromButton() {
        closeWindow()
    }

    @objc private func doneAndCopyFromButton() {
        finishByCopying()
    }

    /// Copies the picture as the file has it and closes the window, without going back
    /// to the panel: what was wanted is on the clipboard. While the editor is up there
    /// may be changes the file does not have yet, so then nothing is copied and the
    /// window says how it is done.
    @discardableResult
    func finishByCopying() -> Bool {
        guard let file, window != nil else {
            return false
        }
        guard editorWindows().isEmpty else {
            show(notice: "Choose Done in Markup first. With ⇧ held, Done copies the picture as well.")
            return false
        }
        copy(file)
        NSLog("Cutter: markup: copied the picture as saved; window closed")
        closeWindow(goingBack: false)
        return true
    }

    // MARK: - What Markup asks and tells

    func sharingService(
        _ sharingService: NSSharingService,
        sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        sharingContentScope.pointee = .item
        return window
    }

    func sharingService(_ sharingService: NSSharingService, sourceFrameOnScreenForShareItem item: Any) -> NSRect {
        guard let imageView, let window = imageView.window else {
            return .zero
        }
        return window.convertToScreen(imageView.convert(pictureFrame(in: imageView), to: nil))
    }

    func sharingService(
        _ sharingService: NSSharingService,
        transitionImageForShareItem item: Any,
        contentRect: UnsafeMutablePointer<NSRect>
    ) -> NSImage? {
        imageView?.image
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        // What comes back is logged by kind only, never by name or content.
        NSLog("Cutter: markup: editor returned %ld item(s): %@", items.count, items.map { String(describing: type(of: $0)) }.joined(separator: ", "))
        guard let file else {
            return
        }
        // Asked now, while the key that went with Done is still down.
        let copying = isShiftHeld()
        EditedPicture.load(from: items) { [weak self] picture in
            DispatchQueue.main.async {
                self?.save(picture, to: file, copying: copying)
            }
        }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError {
            NSLog("Cutter: markup: cancelled; the file is unchanged")
            endWhenTheEditorHasGone()
        } else {
            // The window stays, with its buttons, so the picture can still be edited.
            NSLog("Cutter: markup: the editor failed (%@ %ld)", error.domain, error.code)
            show(notice: "Markup did not open. Try Markup again, or open the picture in Preview.")
        }
    }

    /// Writes what the editor returned over the file. With `copying`, the saved picture
    /// then goes on the clipboard. When it cannot be saved the window stays and says so.
    func save(_ picture: EditedPicture?, to file: URL, copying: Bool = false) {
        guard let picture else {
            NSLog("Cutter: markup: nothing usable came back; the file is unchanged")
            show(notice: "Markup returned nothing that could be saved. The file is unchanged.")
            return
        }
        do {
            // Sizes go in the log, to show a crop and to catch a picture coming back
            // smaller than it went in. Nothing else about the picture does.
            let before = ScreenshotFile.pixelSize(of: file)
            try ScreenshotFile.replace(file, with: picture)
            let after = ScreenshotFile.pixelSize(of: file)
            NSLog(
                "Cutter: markup: saved over the original (%@, %@ pixels, was %@)",
                picture.typeIdentifier, after.map(Self.describe) ?? "unknown", before.map(Self.describe) ?? "unknown"
            )
            onSaved?(file)
            if copying {
                copy(file)
                copiedOnDone = true
                NSLog("Cutter: markup: copied the saved picture")
            }
            // Should the picture window show once more behind the leaving editor, it
            // shows what was saved.
            if let data = try? Data(contentsOf: file), let saved = NSImage(data: data) {
                imageView?.image = saved
            }
            endWhenTheEditorHasGone()
        } catch {
            // The log gets the kind of error; its words, which can name the file, are
            // for the window only.
            NSLog("Cutter: markup: could not save: %@ %ld", (error as NSError).domain, (error as NSError).code)
            imageView?.image = NSImage(contentsOf: file)
            show(notice: "The changes could not be saved, and the file is unchanged. \(error.localizedDescription)")
        }
    }

    /// Puts a line of words above the window's buttons, or takes it away.
    private func show(notice: String?) {
        self.notice = notice
        noticeLabel?.stringValue = notice ?? ""
        noticeLabel?.isHidden = notice == nil
    }

    private static func describe(_ size: (width: Int, height: Int)) -> String {
        "\(size.width)x\(size.height)"
    }

    // MARK: - After Done or Cancel

    /// The editing is over, but the editor may still be on screen, on its way out. The
    /// picture window stays until the editor has gone, and only then closes and leads
    /// back to the screenshots panel.
    ///
    /// Closing at once is what an earlier version did: the panel came back while the
    /// editor was still leaving, and lost the keyboard a third of a second later.
    func endWhenTheEditorHasGone() {
        guard window != nil, endingBegan == nil else {
            return
        }
        endingBegan = now()
        let stillUp = editorWindows()
        // Kinds of window only. These are the editor's; their titles are not Cutter's to log.
        NSLog(
            "Cutter: markup: editing over; the editor has %ld window(s) up: %@",
            stillUp.count, stillUp.map { String(describing: type(of: $0)) }.joined(separator: ", ")
        )
        checkWhetherTheEditorHasGone()
        guard endingBegan != nil else {
            return
        }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            self.checkWhetherTheEditorHasGone()
        }
        RunLoop.main.add(timer, forMode: .common)
        endingTimer = timer
    }

    func checkWhetherTheEditorHasGone() {
        guard let began = endingBegan, window != nil else {
            stopWaitingForTheEditor()
            return
        }
        let waited = now().timeIntervalSince(began)
        let gone = editorWindows().isEmpty
        guard gone || waited >= Self.editorPatience else {
            return
        }
        if gone {
            NSLog("Cutter: markup: the editor was gone after %ld ms", Int((waited * 1000).rounded()))
        } else {
            NSLog("Cutter: markup: the editor is still up after %ld ms; closing the picture window all the same", Int((waited * 1000).rounded()))
        }
        stopWaitingForTheEditor()
        // With the picture copied, the edit ends here and not back in the panel.
        closeWindow(goingBack: !copiedOnDone)
    }

    private func stopWaitingForTheEditor() {
        endingTimer?.invalidate()
        endingTimer = nil
        endingBegan = nil
    }

    private func windowsThatCameWithTheEditor() -> [NSWindow] {
        guard let windowsBeforeTheEditor else {
            return []
        }
        return NSApplication.shared.windows.filter {
            $0.isVisible && $0 !== window && !($0 is KeyPanel) && !windowsBeforeTheEditor.contains(ObjectIdentifier($0))
        }
    }

    // MARK: - The window

    func windowWillClose(_ notification: Notification) {
        let ended = goesBackOnClose ? file : nil
        stopWaitingForTheEditor()
        // Whatever still holds this window, the editor for one, cannot bring it back.
        window?.retire()
        window = nil
        imageView = nil
        noticeLabel = nil
        file = nil
        service = nil
        goesBackOnClose = true
        copiedOnDone = false
        windowsBeforeTheEditor = nil
        // On the next turn of the run loop, when the window is really gone.
        DispatchQueue.main.async { [weak self] in
            self?.windowClosed(goingBackWith: ended)
        }
    }

    /// What follows the window: back to where the edit began, which is the screenshots
    /// panel. If nothing of Cutter's is left on screen after that, Cutter, which came
    /// forward for the editor, steps back for the app that was in front before.
    func windowClosed(goingBackWith file: URL?) {
        if let file {
            onClosed?(file)
        }
        let app = NSApplication.shared
        let hasAWindow = app.windows.contains { $0.isVisible && $0.canBecomeKey }
        if app.isActive, !hasAWindow {
            app.hide(nil)
        }
    }

    private func closeWindow(goingBack: Bool = true) {
        guard let window else {
            return
        }
        goesBackOnClose = goingBack
        window.retire()
        window.close()
    }

    /// The picture's own rectangle inside the image view, which fits it proportionally.
    private func pictureFrame(in view: NSImageView) -> NSRect {
        guard let size = view.image?.size, size.width > 0, size.height > 0 else {
            return view.bounds
        }
        let scale = min(view.bounds.width / size.width, view.bounds.height / size.height, 1)
        let fitted = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(
            x: view.bounds.midX - fitted.width / 2,
            y: view.bounds.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    /// Builds the window without showing it.
    func makeWindow(for image: NSImage) -> MarkupPictureWindow {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let pictureSize = Self.windowPictureSize(for: image.size, in: visible.size)

        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        // The picture takes whatever room the window has; the buttons keep their size.
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            imageView.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: axis)
            imageView.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: axis)
        }
        self.imageView = imageView

        let markup = NSButton(title: "Markup", target: self, action: #selector(startMarkup))
        let preview = NSButton(title: "Open in Preview", target: self, action: #selector(openInPreview))
        // No key of its own: Return and Escape belong to the editor while it is up, and
        // must not close the window under it.
        let close = NSButton(title: "Close", target: self, action: #selector(closeFromButton))
        // ⌘↩, which is nobody else's here. It does nothing while the editor is up.
        let doneAndCopy = NSButton(title: "Done & Copy", target: self, action: #selector(doneAndCopyFromButton))
        doneAndCopy.keyEquivalent = "\r"
        doneAndCopy.keyEquivalentModifierMask = [.command]
        doneAndCopy.toolTip = "Copy the picture as saved and close (⌘↩)"
        let gap = NSView()
        gap.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [markup, preview, gap, doneAndCopy, close])
        buttons.orientation = .horizontal
        buttons.distribution = .fill
        buttons.setContentHuggingPriority(.required, for: .vertical)

        // Words about what went wrong, above the buttons. Not there when all is well.
        let noticeLabel = NSTextField(wrappingLabelWithString: notice ?? "")
        noticeLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        noticeLabel.textColor = .systemRed
        noticeLabel.isSelectable = false
        noticeLabel.isHidden = notice == nil
        noticeLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        noticeLabel.setAccessibilityIdentifier("markup-notice")
        self.noticeLabel = noticeLabel

        let lower = NSStackView(views: [noticeLabel, buttons])
        lower.orientation = .vertical
        lower.alignment = .leading
        lower.spacing = 10
        lower.setContentHuggingPriority(.required, for: .vertical)
        lower.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(imageView)
        content.addSubview(lower)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            imageView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            imageView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            lower.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 14),
            lower.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            lower.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            lower.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            buttons.widthAnchor.constraint(equalTo: lower.widthAnchor),
        ])

        let window = MarkupPictureWindow(
            contentRect: NSRect(x: 0, y: 0, width: pictureSize.width + 32, height: pictureSize.height + 76),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Markup"
        // The one thing about Done that the editor's own button does not say.
        window.subtitle = "Hold ⇧ while choosing Done to copy the picture as well"
        // It takes the panel's place at once, and is gone at once.
        window.animationBehavior = .none
        window.contentView = content
        window.contentMinSize = NSSize(width: 420, height: 300)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    /// The size the picture is shown at: its own size, or smaller to leave room on the
    /// screen, and never tiny.
    static func windowPictureSize(for picture: NSSize, in screen: NSSize) -> NSSize {
        guard picture.width > 0, picture.height > 0 else {
            return NSSize(width: 480, height: 320)
        }
        let limit = NSSize(width: screen.width * 0.8 - 32, height: screen.height * 0.8 - 76)
        let scale = min(limit.width / picture.width, limit.height / picture.height, 1)
        return NSSize(
            width: max((picture.width * scale).rounded(), 388),
            height: max((picture.height * scale).rounded(), 224)
        )
    }
}

/// The window a screenshot is shown in while it is marked up.
///
/// The Markup editor is given this window to work on and keeps hold of it. Once the
/// window has been closed it is retired: asked to come forward or to take the keyboard
/// again, by the editor finishing up or by anything else, it stays away. Otherwise a
/// closed window could come back with nothing behind it, and take the keyboard from the
/// screenshots panel that has replaced it.
final class MarkupPictureWindow: NSWindow {
    private(set) var isRetired = false
    /// How often the window was asked back after retiring. For the log and for tests.
    private(set) var timesAskedBack = 0

    func retire() {
        isRetired = true
    }

    override var canBecomeKey: Bool {
        !isRetired && super.canBecomeKey
    }

    override var canBecomeMain: Bool {
        !isRetired && super.canBecomeMain
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        if staysAway() { return }
        super.makeKeyAndOrderFront(sender)
    }

    override func orderFront(_ sender: Any?) {
        if staysAway() { return }
        super.orderFront(sender)
    }

    override func orderFrontRegardless() {
        if staysAway() { return }
        super.orderFrontRegardless()
    }

    override func makeKey() {
        if staysAway() { return }
        super.makeKey()
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place != .out, staysAway() { return }
        super.order(place, relativeTo: otherWin)
    }

    private func staysAway() -> Bool {
        guard isRetired else {
            return false
        }
        timesAskedBack += 1
        if timesAskedBack == 1 {
            NSLog("Cutter: markup: the closed picture window was asked to come back; it stays closed")
        }
        return true
    }
}

/// A picture as an editor hands it back: its bytes and what format they are in.
struct EditedPicture: Equatable {
    var data: Data
    var typeIdentifier: String

    /// Finds the picture in what Markup returned. The form is not documented, so every
    /// reasonable one is accepted: an item provider, an extension item holding one, a
    /// file, an image, or raw data.
    static func load(from items: [Any], completion: @escaping (EditedPicture?) -> Void) {
        for item in items {
            if let extensionItem = item as? NSExtensionItem, let providers = extensionItem.attachments, !providers.isEmpty {
                load(from: providers, completion: completion)
                return
            }
            if let provider = item as? NSItemProvider {
                // Kinds of data only; nothing here names the file.
                NSLog("Cutter: markup: the returned item offers %@", provider.registeredTypeIdentifiers.joined(separator: ", "))
                let types = provider.registeredTypeIdentifiers
                if let type = types.first(where: { UTType($0)?.conforms(to: .image) == true || UTType($0)?.conforms(to: .pdf) == true }) {
                    provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                        completion(data.map { EditedPicture(data: $0, typeIdentifier: type) })
                    }
                    return
                }
                if let type = types.first(where: { UTType($0)?.conforms(to: .fileURL) == true }) {
                    // A file of the editor's own; its contents are read while it is lent.
                    provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                        guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), let contents = try? Data(contentsOf: url) else {
                            completion(nil)
                            return
                        }
                        completion(EditedPicture(data: contents, typeIdentifier: UTType.image.identifier))
                    }
                    return
                }
                continue
            }
            if let url = item as? URL, let data = try? Data(contentsOf: url) {
                let type = UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.png.identifier
                completion(EditedPicture(data: data, typeIdentifier: type))
                return
            }
            if let image = item as? NSImage, let tiff = image.tiffRepresentation {
                completion(EditedPicture(data: tiff, typeIdentifier: UTType.tiff.identifier))
                return
            }
            if let data = item as? Data {
                completion(EditedPicture(data: data, typeIdentifier: UTType.image.identifier))
                return
            }
        }
        completion(nil)
    }
}

/// Puts an edited picture in place of a screenshot file.
enum ScreenshotFile {
    enum Failure: Error, LocalizedError {
        case notAPicture
        case cannotConvert

        var errorDescription: String? {
            switch self {
            case .notAPicture: return "What came back is not a picture."
            case .cannotConvert: return "The picture could not be written in the file's format."
            }
        }
    }

    /// Replaces the file's contents and keeps what makes it the same screenshot: its
    /// name, its format, the time it was taken, and the mark macOS put on it. The new
    /// contents are written beside the file first, so a failure leaves the original whole.
    static func replace(_ file: URL, with picture: EditedPicture, fileManager: FileManager = .default) throws {
        let data = try contents(of: picture, inTheFormatOf: file)
        let wasMarked = ScreenshotFinder.isMarkedAsScreenCapture(file)
        let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate

        let temporary = file.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).\(file.pathExtension)")
        try data.write(to: temporary)
        do {
            _ = try fileManager.replaceItemAt(file, withItemAt: temporary)
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
        if wasMarked {
            try? ScreenshotFinder.markAsScreenCapture(file)
        }
        if let created {
            try? fileManager.setAttributes([.creationDate: created], ofItemAtPath: file.path)
        }
    }

    /// Width and height in pixels, read from the file's header.
    static func pixelSize(of file: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            return nil
        }
        return (width, height)
    }

    /// The picture's bytes in the format the file's extension names, converted if the
    /// editor returned another format.
    static func contents(of picture: EditedPicture, inTheFormatOf file: URL) throws -> Data {
        guard let wanted = UTType(filenameExtension: file.pathExtension) else {
            throw Failure.notAPicture
        }
        if let got = UTType(picture.typeIdentifier), got.conforms(to: wanted) || wanted.conforms(to: got), got != .image {
            return picture.data
        }
        guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else {
            throw Failure.notAPicture
        }
        // The file already holds exactly this format: keep the bytes as they are.
        if let sourceType = CGImageSourceGetType(source) as String?, UTType(sourceType) == wanted {
            return picture.data
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, wanted.identifier as CFString, 1, nil) else {
            throw Failure.cannotConvert
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure.cannotConvert
        }
        return output as Data
    }
}
