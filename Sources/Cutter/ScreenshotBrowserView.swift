import AVFoundation
import AppKit
import CutterCore
import ImageIO
import QuickLookThumbnailing
import SwiftUI

/// Small versions of the screenshots, made off the main thread and kept while the panel
/// is in use, and with them how long each recording runs.
final class ThumbnailStore {
    private let cache = NSCache<NSString, NSImage>()
    private let durations = NSCache<NSString, NSString>()
    private let pixelSizes = NSCache<NSString, NSValue>()

    /// Longest side in pixels: twice the cell's width, for Retina screens.
    static let pixelSize = 2 * Int(ScreenshotBrowserView.cellWidth)

    func cached(_ screenshot: Screenshot) -> NSImage? {
        cache.object(forKey: key(screenshot))
    }

    /// Reads the file and scales it down. Safe to call from any thread.
    func load(_ screenshot: Screenshot) -> NSImage? {
        if let image = cached(screenshot) {
            return image
        }
        guard let image = Self.thumbnail(of: screenshot.url) else {
            return nil
        }
        cache.setObject(image, forKey: key(screenshot))
        // How large the picture itself is, from the file's header, for showing it at
        // full size later without first having to read all of it.
        if !screenshot.isRecording, let size = ScreenshotFile.pixelSize(of: screenshot.url) {
            pixelSizes.setObject(NSValue(size: NSSize(width: size.width, height: size.height)), forKey: key(screenshot))
        }
        return image
    }

    /// The picture's or recording's own size in pixels, if that is known already.
    func cachedPixelSize(_ screenshot: Screenshot) -> CGSize? {
        pixelSizes.object(forKey: key(screenshot))?.sizeValue
    }

    /// Drops everything kept, after a file's contents have changed. The thumbnails are
    /// made again the next time the panel shows them.
    func forgetEverything() {
        cache.removeAllObjects()
        durations.removeAllObjects()
        pixelSizes.removeAllObjects()
    }

    /// How long a recording runs, as its thumbnail says it, if that is known already.
    func cachedDuration(_ screenshot: Screenshot) -> String? {
        durations.object(forKey: key(screenshot)) as String?
    }

    /// Asks the recording how long it runs, and with that how large its picture is.
    /// The file is read by AVFoundation on its own threads and nothing waits for it:
    /// the answer comes when it is there. Nil for a picture and for a file that does
    /// not say.
    func loadDuration(_ screenshot: Screenshot) async -> String? {
        if let label = cachedDuration(screenshot) {
            return label
        }
        guard screenshot.isRecording else {
            return nil
        }
        let asset = AVURLAsset(url: screenshot.url)
        guard let duration = try? await asset.load(.duration),
              let label = RecordingDuration.label(seconds: CMTimeGetSeconds(duration))
        else {
            return nil
        }
        durations.setObject(label as NSString, forKey: key(screenshot))
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
            // As it plays: a recording can be stored turned on its side.
            let shown = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            pixelSizes.setObject(NSValue(size: shown), forKey: key(screenshot))
        }
        return label
    }

    /// The picture at its own size, or a frame of a recording at the recording's size.
    /// Reads the whole file; call it off the main thread.
    static func fullSize(of screenshot: Screenshot) async -> CGImage? {
        if screenshot.isRecording {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: screenshot.url))
            generator.appliesPreferredTrackTransform = true
            return try? await generator.image(at: .zero).image
        }
        if let source = CGImageSourceCreateWithURL(screenshot.url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return image
        }
        // ImageIO does not read PDFs, which the screenshot tool can be set to write.
        return NSImage(contentsOf: screenshot.url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func key(_ screenshot: Screenshot) -> NSString {
        "\(screenshot.url.path)|\(screenshot.date.timeIntervalSinceReferenceDate)" as NSString
    }

    static func thumbnail(of url: URL) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        if ScreenshotFinder.recordingExtensions.contains(url.pathExtension.lowercased()) {
            return movieThumbnail(of: url)
        }
        // ImageIO does not read PDFs, which the screenshot tool can be set to write.
        return NSImage(contentsOf: url)
    }

    /// A frame of a recording, from the system's own thumbnail service. It answers on
    /// another thread; this waits for it, so call it off the main thread.
    private static func movieThumbnail(of url: URL) -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pixelSize, height: pixelSize),
            scale: 1,
            representationTypes: .thumbnail
        )
        let done = DispatchSemaphore(value: 0)
        var image: NSImage?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            image = representation?.nsImage
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return image
    }
}

/// The contents of the recent-screenshots panel. The panel's surface, glass or blur, is
/// `ScreenshotPanelSurface`; this view draws only what sits on it.
struct ScreenshotBrowserView: View {
    @ObservedObject var model: ScreenshotBrowserModel
    let thumbnails: ThumbnailStore
    /// A plain background for drawing the view off-screen, where the panel's surface is
    /// not available.
    var opaqueBackground = false

    static let cellWidth: CGFloat = 168
    static let cellHeight: CGFloat = 112
    private static let spacing: CGFloat = 12
    private static let padding: CGFloat = 22
    static let size = CGSize(
        width: CGFloat(ScreenshotBrowserModel.columns) * cellWidth
            + CGFloat(ScreenshotBrowserModel.columns - 1) * spacing + 2 * padding,
        height: 580
    )

    var body: some View {
        layout
            .frame(width: Self.size.width, height: Self.size.height)
            .background(opaqueBackground ? Color(nsColor: .windowBackgroundColor) : Color.clear)
            .withoutAnimations()
    }

    /// The thumbnails, or what stands in for them, and below them the buttons, with
    /// the system's separator line between. The panel has no title: it is opened by
    /// its own shortcut and shows what it is.
    ///
    /// macOS 26 can instead let the list scroll beneath the bar and soften it there
    /// (`safeAreaBar` with a scroll edge effect). That is left out on purpose: drawn
    /// off-screen, which is the only way this panel can be checked before it ships, the
    /// list came out empty with it.
    private var layout: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            // Words, not a spinner: nothing in the panel moves.
            Text("Reading the folder…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .loaded:
            // The full-size view takes the grid's place, and the grid is gone while it
            // is up: nothing in it can be clicked or dragged from under the picture.
            if model.isPreviewing, let screenshot = model.selectedScreenshot {
                ScreenshotPreview(screenshot: screenshot, thumbnails: thumbnails, version: model.picturesVersion)
                    .padding(Self.padding)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.perform(.togglePreview)
                    }
            } else {
                grid
            }
        case .empty:
            UnavailableMessage(
                symbol: "photo.on.rectangle.angled",
                title: "No Screenshots Yet",
                detail: "macOS saves screenshots and screen recordings to \(model.folder?.lastPathComponent ?? "the Desktop"). Take one with ⇧⌘3, ⇧⌘4 or ⇧⌘5 and it shows up here."
            )
        case .notAllowed:
            UnavailableMessage(
                symbol: "lock",
                title: "Cutter May Not Read \(model.folder?.lastPathComponent ?? "the Folder")",
                detail: "Allow it under System Settings > Privacy & Security > Files and Folders > Cutter, then open this panel again.",
                actionTitle: "Open Privacy & Security…"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
                model.perform(.close)
            }
        case .failed(let reason):
            UnavailableMessage(symbol: "exclamationmark.triangle", title: "Could Not Read the Screenshots", detail: reason)
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(Self.cellWidth), spacing: Self.spacing),
                        count: ScreenshotBrowserModel.columns
                    ),
                    spacing: 10
                ) {
                    // Each cell is known by its file, in the list and to the scroll view
                    // alike. Known by its place in the list instead, a cell stayed as it
                    // was when the list changed: the grid drew the old pictures while
                    // the keyboard acted on the new list.
                    ForEach(Array(model.screenshots.enumerated()), id: \.element.url) { index, screenshot in
                        ScreenshotCell(
                            screenshot: screenshot,
                            isSelected: model.selection == index,
                            thumbnails: thumbnails,
                            version: model.picturesVersion
                        )
                        .id(screenshot.url)
                        .onTapGesture(count: 2) {
                            model.edit(screenshot)
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            model.selection = index
                        })
                        // Dragging out is AppKit's: the panel has to hear how the drag
                        // ends. This says where the cell is; see `ScreenshotDragOut`.
                        .background(ScreenshotCellMarker(screenshot: screenshot))
                        .contextMenu {
                            if !screenshot.isRecording {
                                Button("Markup") { model.edit(screenshot) }
                            }
                            Button("Open") { model.open(screenshot) }
                            Button("Copy") { model.copy(screenshot) }
                            Button("Show in Finder") { model.reveal(screenshot) }
                            if !screenshot.isRecording {
                                Button("Copy Text") { model.copyText(of: screenshot) }
                            }
                            Divider()
                            Button("Move to Trash") { model.trash(screenshot) }
                        }
                    }
                }
                .padding(.horizontal, Self.padding)
                // The first row is as far from the top of the panel as from its sides.
                .padding(.top, Self.padding)
                .padding(.bottom, 8)
            }
            .onChange(of: model.selectedScreenshot?.url) { selected in
                if let selected {
                    proxy.scrollTo(selected)
                }
            }
            .onAppear {
                // Back from the full-size view, the grid shows what is selected.
                if let selected = model.selectedScreenshot?.url {
                    proxy.scrollTo(selected)
                }
            }
        }
    }

    /// What to do with the selected screenshot, as ordinary buttons with their keys
    /// beside the titles. At the other end, a word about what was just done, or how
    /// many are listed.
    private var footer: some View {
        HStack(spacing: 8) {
            actionButton("Markup", keys: "⌘E", help: "Draw on it or crop it") { model.perform(.edit) }
                .disabled(model.selectedScreenshot?.isRecording ?? true)
            actionButton("Open", keys: "↩", help: "Open in the default app") { model.perform(.open) }
            actionButton("Copy", keys: "⌘C", help: "Copy to the clipboard") { model.perform(.copy) }
            actionButton("Show in Finder", keys: "⌘↩", help: "Show the file in Finder") { model.perform(.reveal) }
            actionButton("Copy Text", keys: "⌘T", help: "Read the text in the picture on this Mac and copy it") { model.perform(.copyText) }
                .disabled((model.selectedScreenshot?.isRecording ?? true) || model.isReadingText)
            Spacer()
            if let status = model.status {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if model.state == .loaded {
                Text(Self.countLabel(model.screenshots.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Self.padding)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    static func countLabel(_ count: Int) -> String {
        if count >= ScreenshotBrowserModel.limit {
            return "Newest \(ScreenshotBrowserModel.limit)"
        }
        return count == 1 ? "1 item" : "\(count) items"
    }

    private func actionButton(_ title: String, keys: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Text(keys)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        // The panel's keys act on the selection; the buttons are for the mouse.
        .focusable(false)
        .disabled(model.selectedScreenshot == nil)
        .help(help)
    }
}

extension View {
    /// Nothing inside animates: a change shows at once. Rows come and go, the selection
    /// moves and the list scrolls without anything sliding or fading.
    func withoutAnimations() -> some View {
        transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }
}

/// The system's own look for "nothing to show" where it exists (macOS 14 and later).
struct UnavailableMessage: View {
    let symbol: String
    let title: String
    let detail: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        if #available(macOS 14.0, *) {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                Text(detail)
            } actions: {
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .padding(.top, 4)
                }
            }
        }
    }
}

/// How long a recording runs, small, in digits that all take the same width.
struct DurationPill: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(.black.opacity(0.6)))
            .accessibilityHidden(true)
    }
}

/// The selected screenshot at full size, or as large as the panel has room for. A
/// recording shows as its first frame, with how long it runs. The small picture stands
/// in, at the size the full one will have, until the full one has been read.
struct ScreenshotPreview: View {
    let screenshot: Screenshot
    let thumbnails: ThumbnailStore
    let version: Int

    @State private var loaded: (screenshot: Screenshot, version: Int, image: NSImage)?
    @State private var duration: String?

    /// Pixels to the point: a screenshot is taken to come from a screen like this one.
    private static var scale: CGFloat {
        max(NSScreen.main?.backingScaleFactor ?? 2, 1)
    }

    /// The full picture once it is read, and until then the small one.
    private var image: NSImage? {
        if let loaded, loaded.screenshot == screenshot, loaded.version == version {
            return loaded.image
        }
        return thumbnails.cached(screenshot)
    }

    /// The picture's own size in points, which it is never drawn larger than: a small
    /// one stays small and sharp. Nil while that is not known.
    private var ownSize: CGSize? {
        if let loaded, loaded.screenshot == screenshot, loaded.version == version {
            return loaded.image.size
        }
        return thumbnails.cachedPixelSize(screenshot).map {
            CGSize(width: $0.width / Self.scale, height: $0.height / Self.scale)
        }
    }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: ownSize?.width, maxHeight: ownSize?.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(.separator, lineWidth: 0.5)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if let duration = thumbnails.cachedDuration(screenshot) ?? duration {
                            DurationPill(label: duration)
                                .padding(8)
                        }
                    }
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            }
            if screenshot.isRecording {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 56))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.45))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: PreviewKey(screenshot: screenshot, version: version)) {
            let screenshot = self.screenshot
            let version = self.version
            duration = await thumbnails.loadDuration(screenshot)
            // Read on a thread of its own: a full-size screenshot takes a moment.
            let picture = await Task.detached(priority: .userInitiated) {
                await ThumbnailStore.fullSize(of: screenshot)
            }.value
            if let picture, !Task.isCancelled {
                let size = NSSize(width: CGFloat(picture.width) / Self.scale, height: CGFloat(picture.height) / Self.scale)
                loaded = (screenshot, version, NSImage(cgImage: picture, size: size))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(screenshot.isRecording ? "Screen recording" : "Screenshot") at full size")
    }

    private struct PreviewKey: Equatable {
        let screenshot: Screenshot
        let version: Int
    }
}

/// One screenshot: the picture, and under it when it was taken.
///
/// Selection looks as it does in Finder's icon view: a quiet fill behind the picture and
/// the label on the system's selection colour, which follows the accent colour chosen in
/// System Settings.
private struct ScreenshotCell: View {
    let screenshot: Screenshot
    let isSelected: Bool
    let thumbnails: ThumbnailStore
    /// Changes when a file has been edited; the picture is then read again.
    let version: Int

    @State private var image: NSImage?
    @State private var duration: String?
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary)
                    .opacity(isSelected ? 1 : (isHovered ? 0.5 : 0))
                if let image = thumbnails.cached(screenshot) ?? image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(.separator, lineWidth: 0.5)
                        )
                        .overlay(alignment: .bottomTrailing) {
                            // How long a recording runs, in the corner of its picture.
                            if let duration = thumbnails.cachedDuration(screenshot) ?? duration {
                                DurationPill(label: duration)
                                    .padding(4)
                            }
                        }
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                        .padding(9)
                }
                if screenshot.isRecording {
                    // The usual sign for something that plays.
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 28))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.45))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                }
            }
            .frame(width: ScreenshotBrowserView.cellWidth, height: ScreenshotBrowserView.cellHeight)

            Text(Self.caption(for: screenshot.date))
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(nsColor: .selectedContentBackgroundColor))
                        .opacity(isSelected ? 1 : 0)
                )
        }
        .frame(width: ScreenshotBrowserView.cellWidth)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onAppear {
            if image == nil {
                loadThumbnail()
            }
        }
        .onChange(of: version) { _ in
            loadThumbnail()
        }
        .onChange(of: screenshot) { _ in
            // The same file with another date is another picture.
            loadThumbnail()
        }
        .task(id: screenshot) {
            // AVFoundation reads the file on threads of its own; nothing waits here.
            duration = await thumbnails.loadDuration(screenshot)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(screenshot.isRecording ? "Screen recording" : "Screenshot"), \(Self.caption(for: screenshot.date))")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// Reading and scaling a full-size screenshot takes a moment, so it happens off the
    /// main thread; the cell shows nothing until then.
    private func loadThumbnail() {
        let store = thumbnails
        let screenshot = self.screenshot
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = store.load(screenshot)
            DispatchQueue.main.async {
                image = loaded
            }
        }
    }

    /// "Today at 9:12 AM", "Yesterday at 5:40 PM", then the date.
    static func caption(for date: Date) -> String {
        formatter.string(from: date)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
