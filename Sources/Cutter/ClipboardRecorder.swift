import AppKit
import CutterCore
import ImageIO
import UniformTypeIdentifiers

/// Whether macOS lets Cutter read what other apps put on the clipboard.
///
/// Since macOS 15.4 the system can ask the user before an app reads the clipboard on
/// its own, and has a setting for each app under Privacy & Security > Paste from Other
/// Apps. Cutter reads the clipboard only when that setting allows it without asking.
/// The question is the user's to answer and Cutter never works around it.
enum ClipboardAccess: Equatable {
    case allowed
    /// macOS asks each time. An app is listed in System Settings, where this can be
    /// changed, only once it has made macOS ask.
    case asks(listed: Bool)
    case denied

    static func current(for pasteboard: NSPasteboard) -> ClipboardAccess {
        guard #available(macOS 15.4, *) else {
            return .allowed
        }
        switch pasteboard.accessBehavior {
        case .alwaysAllow: return .allowed
        case .ask: return .asks(listed: true)
        case .alwaysDeny: return .denied
        case .default: return .asks(listed: false)
        @unknown default: return .asks(listed: false)
        }
    }

    var description: String {
        switch self {
        case .allowed: return "allowed"
        case .asks(listed: true): return "macOS asks each time"
        case .asks(listed: false): return "macOS asks first; it has not asked yet"
        case .denied: return "not allowed"
        }
    }
}

/// Reads what is on a pasteboard into an entry, keeping only what `ClipboardRules` names.
enum ClipboardReader {
    enum Outcome: Equatable {
        case entry(ClipboardEntry)
        /// Marked as a secret, as short-lived or as made by a program: never kept.
        case marked(ClipboardRules.Mark)
        /// Copied on another device and not fetched from it.
        case fromAnotherDevice
        /// Offered in formats Cutter keeps none of.
        case nothingToKeep(formats: Int)
        case empty
    }

    /// `frontApp` is the bundle identifier of the app in front, which is taken to be
    /// where the copy came from unless the copy says otherwise itself.
    static func read(_ pasteboard: NSPasteboard, at date: Date, frontApp: String? = nil) -> Outcome {
        let items = pasteboard.pasteboardItems ?? []
        let offered = items.map { $0.types.map(\.rawValue) }
        let all = (pasteboard.types ?? []).map(\.rawValue) + offered.flatMap { $0 }
        if let mark = ClipboardRules.mark(in: all) {
            return .marked(mark)
        }
        if ClipboardRules.isFromAnotherDevice(all) {
            return .fromAnotherDevice
        }
        guard let plan = ClipboardRules.plan(for: offered) else {
            return all.isEmpty ? .empty : .nothingToKeep(formats: Set(all).count)
        }

        var kept: [[ClipboardEntry.Representation]] = []
        for (item, types) in zip(items, plan.types) where !types.isEmpty {
            var representations = types.compactMap { type -> ClipboardEntry.Representation? in
                guard let data = item.data(forType: NSPasteboard.PasteboardType(type)), !data.isEmpty else {
                    return nil
                }
                return ClipboardEntry.Representation(type: type, data: data)
            }
            switch plan.kind {
            case .text:
                // Rich text without its plain text is not something a list can show.
                guard representations.contains(where: { $0.type == ClipboardRules.plainText }) else {
                    continue
                }
            case .image:
                representations = representations.map(compact)
            case .files:
                break
            }
            if !representations.isEmpty {
                kept.append(representations)
            }
        }
        guard !kept.isEmpty else {
            return .empty
        }
        // Some apps say on the copy which app it is from; that is better than a guess.
        var source = frontApp
        if all.contains(ClipboardRules.sourceMark),
           let named = pasteboard.string(forType: NSPasteboard.PasteboardType(ClipboardRules.sourceMark)), !named.isEmpty {
            source = named
        }
        return .entry(ClipboardEntry(date: date, kind: plan.kind, items: kept, source: source))
    }

    /// A TIFF, which is how many apps hand over a picture, is several times the size of
    /// the same picture as a PNG. It is kept as a PNG when that is smaller; nothing of
    /// the picture is lost.
    static func compact(_ representation: ClipboardEntry.Representation) -> ClipboardEntry.Representation {
        guard representation.type == UTType.tiff.identifier,
              let source = CGImageSourceCreateWithData(representation.data as CFData, nil),
              CGImageSourceGetCount(source) == 1
        else {
            return representation
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return representation
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination), output.length > 0, output.length < representation.data.count else {
            return representation
        }
        return ClipboardEntry.Representation(type: UTType.png.identifier, data: output as Data)
    }
}

/// Puts an entry back on a pasteboard, in the formats it was kept in.
enum ClipboardWriter {
    /// Returns the pasteboard's change count after the write, by which the write can be
    /// told from a copy the user makes.
    @discardableResult
    static func write(_ entry: ClipboardEntry, to pasteboard: NSPasteboard) -> Int {
        pasteboard.clearContents()
        let items = entry.items.map { representations -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for representation in representations {
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            return item
        }
        pasteboard.writeObjects(items)
        return pasteboard.changeCount
    }
}

/// Remembers what is copied while Cutter runs.
///
/// macOS does not tell an app when the clipboard changes; it keeps a count of changes
/// that an app can look at. The recorder looks at that count twice a second, which reads
/// nothing of what was copied, and reads the clipboard itself only when the count has
/// moved and macOS allows Cutter to read without asking.
///
/// The history is kept in memory. Nothing of it is written anywhere, and it is gone
/// when Cutter quits.
final class ClipboardRecorder: ObservableObject {
    /// Everything this takes from outside, replaceable in tests.
    struct Environment {
        var access: (NSPasteboard) -> ClipboardAccess = ClipboardAccess.current(for:)
        var now: () -> Date = { Date() }
        /// The bundle identifier of the app in front. Kept with the entry, in memory, to
        /// show where it came from; never logged.
        var frontApp: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        /// Counts, kinds, sizes and ages. Never what was copied.
        var log: (String) -> Void = { NSLog("Cutter: clipboard history: %@", $0) }
    }

    static let pollInterval: TimeInterval = 0.5

    @Published private(set) var history: ClipboardHistory
    @Published private(set) var access: ClipboardAccess = .allowed
    /// Copies made while Cutter was not allowed to read them.
    @Published private(set) var copiesNotRead = 0

    let pasteboard: NSPasteboard
    var environment: Environment
    private var seenChangeCount: Int
    /// The change Cutter made itself by putting an entry back.
    private var ownChangeCount: Int?
    /// macOS said it would ask first, was given the occasion, and did not.
    private var macOSDidNotAsk = false
    private var hasLoggedAccess = false
    private var timer: Timer?

    /// The pasteboard is always named by the caller: only the app itself watches the
    /// general one, and nothing else, a test least of all, does so by leaving it out.
    init(pasteboard: NSPasteboard, limits: ClipboardHistory.Limits = .init(), environment: Environment = Environment()) {
        self.pasteboard = pasteboard
        self.environment = environment
        history = ClipboardHistory(limits: limits)
        // What is on the clipboard now was copied before Cutter looked. It is not read.
        seenChangeCount = pasteboard.changeCount
    }

    deinit {
        timer?.invalidate()
    }

    /// Starts looking for copies.
    func start() {
        refreshAccess()
        guard timer == nil else {
            return
        }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.check()
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Asks macOS what Cutter may do. This reads a setting, not the clipboard.
    @discardableResult
    func refreshAccess() -> ClipboardAccess {
        var current = environment.access(pasteboard)
        if current == .asks(listed: false), macOSDidNotAsk {
            current = .allowed
        }
        if current != access || !hasLoggedAccess {
            hasLoggedAccess = true
            environment.log("reading the clipboard: \(current.description)")
        }
        if current != access {
            access = current
        }
        return current
    }

    /// Looks whether something was copied since the last look, and keeps it if Cutter
    /// may read it.
    func check() {
        let count = pasteboard.changeCount
        guard count != seenChangeCount else {
            return
        }
        seenChangeCount = count
        if count == ownChangeCount {
            return
        }
        guard refreshAccess() == .allowed else {
            // Nothing is read: reading would make macOS put its question up, and it
            // would do so at every copy.
            copiesNotRead += 1
            return
        }
        record(at: count)
    }

    private func record(at count: Int) {
        let outcome = ClipboardReader.read(pasteboard, at: environment.now(), frontApp: environment.frontApp())
        // Copied again while it was being read: the next look takes the newer one.
        guard pasteboard.changeCount == count else {
            return
        }
        switch outcome {
        case .entry(let entry):
            let size = Self.size(entry.byteCount)
            switch history.add(entry) {
            case .added:
                environment.log("kept \(entry.kind.rawValue), \(size); \(summary)")
            case .movedToTop:
                environment.log("\(entry.kind.rawValue) copied again, moved to the top; \(summary)")
            case .tooLarge:
                environment.log("not kept: \(entry.kind.rawValue) of \(size) is over the limit of \(Self.size(history.limits.bytesPerEntry))")
            }
        case .marked(let mark):
            environment.log("not kept: marked \(mark.rawValue)")
        case .fromAnotherDevice:
            environment.log("not kept: copied on another device")
        case .nothingToKeep(let formats):
            environment.log("not kept: none of its \(formats) formats is text, a picture or a file")
        case .empty:
            break
        }
    }

    /// One deliberate read, at the user's request, while macOS is set to ask: it makes
    /// macOS put its question up, after which Cutter is listed under Paste from Other
    /// Apps in System Settings.
    func askMacOS() {
        guard access != .allowed else {
            return
        }
        let before = environment.access(pasteboard)
        environment.log("reading once at the user's request, so that macOS asks")
        let count = pasteboard.changeCount
        seenChangeCount = count
        let outcome = ClipboardReader.read(pasteboard, at: environment.now(), frontApp: environment.frontApp())
        let after = environment.access(pasteboard)
        if before == .asks(listed: false), after == .asks(listed: false) {
            // It said it would ask and it did not: this macOS does not ask.
            macOSDidNotAsk = true
            environment.log("macOS did not ask")
        }
        if case .entry(let entry) = outcome, pasteboard.changeCount == count, count != ownChangeCount {
            if history.add(entry) != .tooLarge {
                environment.log("kept \(entry.kind.rawValue), \(Self.size(entry.byteCount)); \(summary)")
            }
        }
        refreshAccess()
    }

    /// Puts an entry back on the clipboard, for pasting, and brings it to the top.
    func put(_ entry: ClipboardEntry) {
        let count = ClipboardWriter.write(entry, to: pasteboard)
        ownChangeCount = count
        seenChangeCount = count
        history.moveToTop(id: entry.id, date: environment.now())
    }

    func remove(_ id: ClipboardEntry.ID) {
        history.remove(id: id)
        environment.log("one entry removed; \(summary)")
    }

    func clear() {
        let count = history.entries.count
        history.clear()
        copiesNotRead = 0
        environment.log("cleared, \(count) removed")
    }

    private var summary: String {
        "\(history.entries.count) in the history, \(Self.size(history.byteCount))"
    }

    static func size(_ bytes: Int) -> String {
        switch bytes {
        case ..<1024: return "\(bytes) bytes"
        case ..<(1024 * 1024): return String(format: "%.1f KB", Double(bytes) / 1024)
        default: return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
        }
    }
}
