#if DEBUG
import AppKit
import CutterCore
import SwiftUI

/// Draws the contents of the clipboard-history panel into a PNG without showing it,
/// filled with made-up copies on a pasteboard of its own. The real clipboard is neither
/// read nor written.
///
/// The drawing has a plain background; the panel's real surface cannot be drawn
/// off-screen. Debug builds only:
///
///     .build/debug/Cutter --snapshot-clipboard <file.png> [list | empty | ask | setting | denied]
enum ClipboardPanelSnapshot {
    static func run(to path: String?, state: String?) -> Int32 {
        guard let path else {
            print("usage: Cutter --snapshot-clipboard <file.png> [list | empty | ask | setting | denied]")
            return 2
        }
        _ = NSApplication.shared

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Cutter-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let end = Date()
        var clock = end
        var access = ClipboardAccess.allowed
        var environment = ClipboardRecorder.Environment()
        environment.access = { _ in access }
        environment.now = { clock }
        environment.log = { _ in }
        let recorder = ClipboardRecorder(pasteboard: pasteboard, environment: environment)

        do {
            if (state ?? "list") == "list" {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try copySamples(to: pasteboard, folder: folder, end: end, recorder: recorder) { clock = $0 }
            }
            switch state {
            case "ask": access = .asks(listed: false)
            case "setting": access = .asks(listed: true)
            case "denied": access = .denied
            default: break
            }

            let model = ClipboardPanelModel(recorder: recorder)
            model.environment.canPaste = { true }
            model.prepare()
            let thumbnails = ClipboardThumbnails()
            for entry in model.entries {
                _ = thumbnails.load(entry)
            }
            let view = NSHostingView(rootView: ClipboardHistoryView(model: model, thumbnails: thumbnails, opaqueBackground: true, now: end))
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

    /// Made-up copies, oldest first, each read by the recorder the way a real one is.
    private static func copySamples(
        to pasteboard: NSPasteboard,
        folder: URL,
        end: Date,
        recorder: ClipboardRecorder,
        setClock: (Date) -> Void
    ) throws {
        func copy(secondsAgo: TimeInterval, _ write: () -> Void) {
            setClock(end.addingTimeInterval(-secondsAgo))
            pasteboard.clearContents()
            write()
            recorder.check()
        }

        copy(secondsAgo: 3 * 86400) { pasteboard.setString("Lorem ipsum dolor sit amet, consectetur adipiscing elit.", forType: .string) }
        copy(secondsAgo: 5 * 3600) { pasteboard.setString("https://example.com/a/made-up/address?for=the-drawing", forType: .string) }
        let files = ["Quarterly plan.pdf", "Budget.numbers", "Notes.txt"].map { folder.appendingPathComponent($0) }
        for file in files {
            try Data("sample".utf8).write(to: file)
        }
        copy(secondsAgo: 2 * 3600) { pasteboard.writeObjects(files as [NSURL]) }
        copy(secondsAgo: 40 * 60) { pasteboard.writeObjects([files[0] as NSURL]) }
        copy(secondsAgo: 12 * 60) {
            pasteboard.setString(
                "func greet(_ name: String) -> String {\n    return \"Hello, \\(name)!\"\n}\n\nprint(greet(\"world\"))",
                forType: .string
            )
        }
        copy(secondsAgo: 5 * 60) {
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
        copy(secondsAgo: 70) { pasteboard.setString("A short made-up line", forType: .string) }
        copy(secondsAgo: 4) {
            pasteboard.setString(
                "The newest entry is at the top and is the one Return pastes. This one is long enough to run over onto a second line, which is as far as a row goes before it is cut off with an ellipsis so that every row stays the same height in the list.",
                forType: .string
            )
        }
    }
}
#endif
