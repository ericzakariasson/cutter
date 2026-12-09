#if DEBUG
import AppKit
import CutterCore
import SwiftUI

/// Draws the contents of the clipboard-history panel into a PNG without showing it,
/// filled with made-up copies on a pasteboard of its own. The real clipboard is neither
/// read nor written.
///
/// The copies are made up. They are said to come from apps that ship with macOS, whose
/// names and icons are read from the Mac the drawing is made on, and the copied files
/// from a folder that does not exist. So the picture shows nothing of that Mac but
/// macOS's own apps, its font and its symbols, and how it is set to look: light or
/// dark, and the colour of the selection. It can be published.
///
/// The drawing has a plain background; the panel's real surface cannot be drawn
/// off-screen. Debug builds only:
///
///     .build/debug/Cutter --snapshot-clipboard <file.png> [list | pinned | filter | selected | nothing | text | text-selected | picture | files | credentials | credential-preview | credential-revealed | credential-check | empty | ask | setting | denied]
enum ClipboardPanelSnapshot {
    static func run(to path: String?, state: String?) -> Int32 {
        guard let path else {
            print("usage: Cutter --snapshot-clipboard <file.png> [list | pinned | filter | selected | nothing | text | text-selected | picture | files | credentials | credential-preview | credential-revealed | credential-check | empty | ask | setting | denied]")
            return 2
        }
        _ = NSApplication.shared

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let end = Date()
        var clock = end
        var access = ClipboardAccess.allowed
        var front: String?
        var environment = ClipboardRecorder.Environment()
        environment.access = { _ in access }
        environment.now = { clock }
        environment.frontApp = { front }
        environment.log = { _ in }
        environment.home = nil
        // One thing after the other, so that the drawing does not depend on timing.
        environment.inBackground = { $0() }
        environment.onMain = { $0() }
        let recorder = ClipboardRecorder(pasteboard: pasteboard, environment: environment)

        do {
            let state = state ?? "list"
            if !["empty", "ask", "setting", "denied"].contains(state) {
                copySamples(to: pasteboard, end: end, recorder: recorder, withCredentials: state.hasPrefix("credential")) { secondsAgo, app in
                    clock = end.addingTimeInterval(-secondsAgo)
                    front = app
                }
            }
            switch state {
            case "ask": access = .asks(listed: false)
            case "setting": access = .asks(listed: true)
            case "denied": access = .denied
            default: break
            }

            let model = ClipboardPanelModel(recorder: recorder)
            model.environment.canPaste = { true }
            model.environment.inBackground = { $0() }
            model.environment.onMain = { $0() }
            model.prepare()
            let thumbnails = ClipboardThumbnails()
            for entry in model.entries {
                _ = thumbnails.load(entry)
            }
            // The panel as it is after a few keys, pressed here on the model.
            func select(_ kind: ClipboardEntry.Kind, holding word: String = "") {
                model.selectedID = model.entries.first { $0.kind == kind && (word.isEmpty || ($0.text ?? "").contains(word)) }?.id
            }
            switch state {
            case "pinned", "filter", "selected", "text", "text-selected", "picture", "files":
                // Two entries pinned: a colour and a link.
                select(.text, holding: "#FF9F0A")
                model.perform(.togglePin)
                select(.text, holding: "example.org")
                model.perform(.togglePin)
                model.prepare()
            default: break
            }
            switch state {
            case "filter": model.perform(.type("exam"))
            case "selected":
                model.perform(.type("exam"))
                model.perform(.selectAll)
            case "nothing": model.perform(.type("zebra crossing"))
            case "text", "text-selected":
                select(.text, holding: "func greet")
                model.perform(.togglePreview)
                if state == "text-selected" {
                    model.perform(.selectAll)
                }
            case "picture":
                select(.image)
                model.perform(.togglePreview)
            case "files":
                model.selectedID = model.entries.first { $0.fileURLs.count > 1 }?.id
                model.perform(.togglePreview)
            case "credential-preview", "credential-revealed":
                model.selectedID = model.entries.first { $0.secret == .apiKey }?.id
                model.perform(.togglePreview)
                if state == "credential-revealed" {
                    model.perform(.toggleReveal)
                }
            default: break
            }

            func draw() throws -> NSBitmapImageRep {
                let view = NSHostingView(rootView: ClipboardHistoryView(
                    model: model, thumbnails: thumbnails, opaqueBackground: true, now: end
                ))
                let window = NSWindow(
                    contentRect: NSRect(origin: .zero, size: ClipboardHistoryView.size),
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                window.contentView = view
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                window.contentView = nil
                return bitmap
            }

            // The list with hidden rows above the preview of one of them, in one picture.
            if state == "credential-check" {
                let list = try draw()
                model.selectedID = model.entries.first { $0.secret == .apiKey }?.id
                model.perform(.togglePreview)
                let preview = try draw()
                let gap = 24
                guard let both = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: list.pixelsWide, pixelsHigh: list.pixelsHigh + preview.pixelsHigh + gap,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                ), let context = NSGraphicsContext(bitmapImageRep: both) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                NSColor.gray.setFill()
                NSRect(x: 0, y: 0, width: both.pixelsWide, height: both.pixelsHigh).fill()
                list.draw(in: NSRect(x: 0, y: preview.pixelsHigh + gap, width: list.pixelsWide, height: list.pixelsHigh))
                preview.draw(in: NSRect(x: 0, y: 0, width: preview.pixelsWide, height: preview.pixelsHigh))
                NSGraphicsContext.restoreGraphicsState()
                guard let data = both.representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try data.write(to: URL(fileURLWithPath: path))
                print("Wrote \(path): \(model.entries.count) made-up entries, \(model.entries.filter(\.isHidden).count) hidden, \(both.pixelsWide)x\(both.pixelsHigh) pixels")
                return 0
            }
            let view = NSHostingView(rootView: ClipboardHistoryView(
                model: model, thumbnails: thumbnails, opaqueBackground: true, now: end
            ))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: ClipboardHistoryView.size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))

            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: URL(fileURLWithPath: path))
            print("Wrote \(path): \(model.entries.count) made-up entries, \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) pixels")
            return 0
        } catch {
            print("Failed: \(error.localizedDescription)")
            return 1
        }
    }

    /// Where the made-up files are said to be. The folder does not exist.
    static let sampleFolder = URL(fileURLWithPath: "/Volumes/Sample/Documents", isDirectory: true)

    /// Made-up copies, oldest first, each read by the recorder the way a real one is.
    private static func copySamples(
        to pasteboard: NSPasteboard,
        end: Date,
        recorder: ClipboardRecorder,
        withCredentials: Bool = false,
        set: (_ secondsAgo: TimeInterval, _ app: String) -> Void
    ) {
        func copy(secondsAgo: TimeInterval, in app: String, _ write: () -> Void) {
            set(secondsAgo, app)
            pasteboard.clearContents()
            write()
            recorder.check()
        }
        func text(_ string: String) {
            pasteboard.setString(string, forType: .string)
        }
        func link(_ address: String, name: String? = nil) {
            let item = NSPasteboardItem()
            item.setString(address, forType: .string)
            item.setString(address, forType: NSPasteboard.PasteboardType(ClipboardRules.url))
            if let name {
                item.setString(name, forType: NSPasteboard.PasteboardType(ClipboardRules.urlName))
            }
            pasteboard.writeObjects([item])
        }
        // Copied files are references; the files themselves need not exist.
        let files = ["Quarterly plan.pdf", "Budget.numbers", "Notes.txt"].map { sampleFolder.appendingPathComponent($0) }

        copy(secondsAgo: 3 * 86400, in: "com.apple.TextEdit") { text("Lorem ipsum dolor sit amet, consectetur adipiscing elit.") }
        copy(secondsAgo: 5 * 3600, in: "com.apple.Safari") { link("https://www.example.com/guides/getting-started/installation") }
        copy(secondsAgo: 2 * 3600, in: "com.apple.finder") { pasteboard.writeObjects(files as [NSURL]) }
        copy(secondsAgo: 40 * 60, in: "com.apple.finder") { pasteboard.writeObjects([files[0] as NSURL]) }
        copy(secondsAgo: 12 * 60, in: "com.apple.Terminal") {
            text("{\n    // a made-up function\n    func greet(_ name: String) -> String {\n        return \"Hello, \\(name)!\"\n    }\n}")
        }
        copy(secondsAgo: 5 * 60, in: "com.apple.Preview") {
            let picture = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { bounds in
                NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: bounds, angle: -60)
                NSColor(white: 0.98, alpha: 1).setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 110, dy: 80), xRadius: 12, yRadius: 12).fill()
                return true
            }
            if let tiff = picture.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }
        copy(secondsAgo: 3 * 60, in: "com.apple.DigitalColorMeter") { text("#FF9F0A") }
        copy(secondsAgo: 70, in: "com.apple.Safari") {
            link("https://example.org/articles/2026/a-made-up-article?ref=sample", name: "A made-up article about arranging windows")
        }
        copy(secondsAgo: 30, in: "com.apple.Safari") { link("https://www.example.com/search?q=made-up+words") }
        copy(secondsAgo: 4, in: "com.apple.Notes") {
            text("Ask the made-up plumber about the estimate\nand whether Tuesday still works")
        }
        guard withCredentials else {
            return
        }
        // Made-up credentials, put together from pieces so that no line of this file
        // holds anything shaped like a real one.
        let filler = String(repeating: "Ab3dEf7h", count: 6)
        copy(secondsAgo: 3, in: "com.apple.Terminal") { text(["sk", "-", "proj-", filler].joined()) }
        copy(secondsAgo: 2, in: "com.apple.Safari") {
            text(["postgres", "://", "made-up-user", ":", "m4de-up-w0rd", "@", "db.example.com", "/sample"].joined())
        }
        copy(secondsAgo: 1, in: "com.apple.TextEdit") { text(["DB_PASS", "WORD", "=", "m4de-up-w0rd"].joined()) }
    }
}
#endif
