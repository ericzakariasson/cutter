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
    ///
    /// With `compacting` off, a picture is left in the format it came in; making it
    /// smaller takes time and is the caller's to do, off the main thread.
    static func read(_ pasteboard: NSPasteboard, at date: Date, frontApp: String? = nil, compacting: Bool = true) -> Outcome {
        let items = pasteboard.pasteboardItems ?? []
        let offered = items.map { $0.types.map(\.rawValue) }
        let all = (pasteboard.types ?? []).map(\.rawValue) + offered.flatMap { $0 }
        if let mark = ClipboardRules.mark(in: all) {
            return .marked(mark)
        }
        if ClipboardRules.isFromAnotherDevice(all) {
            return .fromAnotherDevice
        }

        // Each format is asked for once, however often it is looked at here.
        var read: [Int: [String: Data]] = [:]
        func data(of index: Int, _ type: String) -> Data? {
            if let known = read[index]?[type] {
                return known
            }
            let data = items[index].data(forType: NSPasteboard.PasteboardType(type))
            read[index, default: [:]][type] = data ?? Data()
            return data
        }

        // Text that comes with a picture is looked at first: text that says nothing
        // is not what was copied, the picture is.
        var textIsBlank = false
        if ClipboardRules.offersTextAndPicture(offered) {
            textIsBlank = offered.indices.allSatisfy { index in
                guard offered[index].contains(ClipboardRules.plainText) else {
                    return true
                }
                let text = data(of: index, ClipboardRules.plainText).map { String(decoding: $0, as: UTF8.self) } ?? ""
                return ClipboardRules.isBlank(text)
            }
        }
        guard let plan = ClipboardRules.plan(for: offered, textIsBlank: textIsBlank) else {
            return all.isEmpty ? .empty : .nothingToKeep(formats: Set(all).count)
        }

        var kept: [[ClipboardEntry.Representation]] = []
        for (index, types) in plan.types.enumerated() where !types.isEmpty {
            var types = types
            // The picture beside a copied file is read only when the file is a picture:
            // beside any other file it would be the file's icon.
            if plan.kind == .files, types.count > 1, !isPictureFile(data(of: index, ClipboardRules.fileURL)) {
                types = [ClipboardRules.fileURL]
            }
            let representations = types.compactMap { type -> ClipboardEntry.Representation? in
                guard let data = data(of: index, type), !data.isEmpty else {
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
            case .files:
                // A picture without the file it came with is not a copied file.
                guard representations.contains(where: { $0.type == ClipboardRules.fileURL }) else {
                    continue
                }
            case .image:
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
        let entry = ClipboardEntry(date: date, kind: plan.kind, items: kept, source: source)
        return .entry(compacting ? compacted(entry) : entry)
    }

    /// Whether a file reference on the clipboard names a picture file, by the file's
    /// extension. The file is not looked at.
    static func isPictureFile(_ reference: Data?) -> Bool {
        guard let reference, let url = URL(dataRepresentation: reference, relativeTo: nil) else {
            return false
        }
        // Finder hands out references to files; the path has the name.
        let file = (url as NSURL).filePathURL ?? url
        return UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) ?? false
    }

    /// Whether the entry holds a picture that `compacted` would try to make smaller.
    static func needsCompacting(_ entry: ClipboardEntry) -> Bool {
        entry.kind != .text && entry.items.contains { $0.contains { $0.type == UTType.tiff.identifier } }
    }

    /// The entry with its pictures made smaller where they can be. This encodes the
    /// whole picture again and takes time in proportion to its size.
    static func compacted(_ entry: ClipboardEntry) -> ClipboardEntry {
        guard needsCompacting(entry) else {
            return entry
        }
        var entry = entry
        entry.items = entry.items.map { $0.map(compact) }
        return entry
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

/// What is worked out of an entry once, when it is taken in: how its row describes it,
/// what is searched of it, and the size of its picture. Made off the main thread for
/// an entry large enough for that to matter.
struct ClipboardFacts: Equatable {
    struct PixelSize: Equatable {
        var width: Int
        var height: Int
    }

    var digest: ClipboardDigest
    /// Of a picture entry, read from the picture's header.
    var pixelSize: PixelSize?

    /// Safe to call from any thread.
    static func make(_ entry: ClipboardEntry, home: String?) -> ClipboardFacts {
        var pixelSize: PixelSize?
        // Of a hidden picture not even its size is worked out.
        if entry.kind == .image, !entry.isHidden, let data = entry.image?.data, let size = ClipboardThumbnails.pixelSize(of: data) {
            pixelSize = PixelSize(width: size.width, height: size.height)
        }
        return ClipboardFacts(digest: ClipboardDigest(entry, home: home), pixelSize: pixelSize)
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
/// The clipboard is read on the main thread, where it was copied to. What follows
/// happens on a queue of its own, one entry after the other, so that the entries reach
/// the history in the order they were copied: making a picture smaller, looking at the
/// text for a credential, and working out how the entry is described and searched.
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
        /// The user's home folder, shown as `~` in the folder of a copied file.
        var home: String? = NSHomeDirectory()
        /// Work that takes time, done one piece after the other off the main thread.
        var inBackground: (@escaping () -> Void) -> Void = { ClipboardRecorder.workQueue.async(execute: $0) }
        var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    }

    static let pollInterval: TimeInterval = 0.5
    private static let workQueue = DispatchQueue(label: "com.ericzakariasson.Cutter.clipboard", qos: .userInitiated)

    @Published private(set) var history: ClipboardHistory
    /// What was worked out of each entry in the history. Gone with its entry.
    private(set) var facts: [ClipboardEntry.ID: ClipboardFacts] = [:]
    /// Called with the entries that have just left the history, whatever the reason:
    /// removed, cleared, or given up for a newer copy. Whoever keeps anything made of
    /// an entry lets go of it here.
    var onForgotten: (([ClipboardEntry.ID]) -> Void)?
    /// Entries read and still being worked on before they reach the history.
    private(set) var entriesOnTheirWay = 0
    /// Goes up when the history is cleared: an entry copied before that and still on
    /// its way is not kept.
    private var clearings = 0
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
        let outcome = ClipboardReader.read(pasteboard, at: environment.now(), frontApp: environment.frontApp(), compacting: false)
        // Copied again while it was being read: the next look takes the newer one.
        guard pasteboard.changeCount == count else {
            return
        }
        switch outcome {
        case .entry(let entry):
            take(entry)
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

    /// Takes an entry that was just read into the history.
    ///
    /// Before it gets there it is worked on, off the main thread: a picture is made
    /// smaller, the text is looked at for a credential, and how the entry is described
    /// and searched is worked out. One entry after the other, so that none overtakes.
    /// An entry reaches the history, and so the screen, only once it is known whether
    /// it is to be hidden.
    private func take(_ entry: ClipboardEntry) {
        let compacts = ClipboardReader.needsCompacting(entry)
        if !compacts, entry.byteCount > history.limits.bytesPerEntry {
            keep(entry, facts: nil)
            return
        }
        let home = environment.home
        entriesOnTheirWay += 1
        let clearings = self.clearings
        let limit = history.limits.bytesPerEntry
        environment.inBackground { [environment] in
            var worked = ClipboardReader.compacted(entry)
            var facts: ClipboardFacts?
            if worked.byteCount <= limit {
                worked.secret = ClipboardSecrets.kind(of: worked)
                facts = ClipboardFacts.make(worked, home: home)
            }
            environment.onMain { [weak self] in
                guard let self else {
                    return
                }
                self.entriesOnTheirWay -= 1
                guard clearings == self.clearings else {
                    self.environment.log("not kept: the history was cleared while one \(worked.kind.rawValue) was on its way")
                    return
                }
                self.keep(worked, facts: facts)
            }
        }
    }

    private func keep(_ entry: ClipboardEntry, facts: ClipboardFacts?) {
        let size = Self.size(entry.byteCount)
        var result = ClipboardHistory.AddResult.tooLarge
        change(adding: facts.map { [entry.id: $0] } ?? [:]) { result = $0.add(entry) }
        switch result {
        case .added:
            // That it is hidden, not what it was recognised as.
            environment.log("kept \(entry.kind.rawValue), \(size)\(entry.isHidden ? ", hidden" : ""); \(summary)")
        case .movedToTop:
            environment.log("\(entry.kind.rawValue) copied again, moved to the top; \(summary)")
        case .tooLarge:
            environment.log("not kept: \(entry.kind.rawValue) of \(size) is over the limit of \(Self.size(history.limits.bytesPerEntry))")
        }
    }

    /// Every change to the history goes through here. What was worked out of an entry
    /// goes when the entry goes, and whoever else keeps something of it is told.
    private func change(adding new: [ClipboardEntry.ID: ClipboardFacts] = [:], _ body: (inout ClipboardHistory) -> Void) {
        var next = history
        body(&next)
        let kept = Set(next.entries.map(\.id))
        let gone = history.entries.map(\.id).filter { !kept.contains($0) }
        gone.forEach { facts[$0] = nil }
        for (id, value) in new where kept.contains(id) {
            facts[id] = value
        }
        // The facts are in place before the history says that it changed.
        history = next
        if !gone.isEmpty {
            onForgotten?(gone)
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
        let outcome = ClipboardReader.read(pasteboard, at: environment.now(), frontApp: environment.frontApp(), compacting: false)
        let after = environment.access(pasteboard)
        if before == .asks(listed: false), after == .asks(listed: false) {
            // It said it would ask and it did not: this macOS does not ask.
            macOSDidNotAsk = true
            environment.log("macOS did not ask")
        }
        if case .entry(let entry) = outcome, pasteboard.changeCount == count, count != ownChangeCount {
            take(entry)
        }
        refreshAccess()
    }

    /// Puts an entry back on the clipboard, for pasting, and brings it to the top.
    func put(_ entry: ClipboardEntry) {
        write(entry, usedAs: entry)
    }

    /// Puts only the entry's text on the clipboard, without the formatting that was
    /// kept with it: the text of a text entry, the paths of copied files. A picture
    /// has no text and is put back as the picture it is. Returns whether it was text
    /// that went on.
    @discardableResult
    func putPlainText(_ entry: ClipboardEntry) -> Bool {
        let plain = entry.asPlainText
        write(plain ?? entry, usedAs: entry)
        return plain != nil
    }

    /// Records a pasteboard change Cutter made itself (such as transient emoji insertion)
    /// so the recorder does not treat it as a user copy.
    func noteInternalChange(_ changeCount: Int) {
        ownChangeCount = changeCount
        seenChangeCount = changeCount
    }

    private func write(_ written: ClipboardEntry, usedAs entry: ClipboardEntry) {
        let count = ClipboardWriter.write(written, to: pasteboard)
        ownChangeCount = count
        seenChangeCount = count
        let date = environment.now()
        change { $0.moveToTop(id: entry.id, date: date) }
    }

    func remove(_ id: ClipboardEntry.ID) {
        change { $0.remove(id: id) }
        environment.log("one entry removed; \(summary)")
    }

    /// Forgets everything that is not pinned, also what was read and has not reached
    /// the history yet.
    func clear() {
        let before = history.entries.count
        clearings += 1
        change { $0.clear() }
        copiesNotRead = 0
        let kept = history.entries.count
        environment.log("cleared, \(before - kept) removed\(kept > 0 ? ", \(kept) pinned kept" : "")")
    }

    /// The user's word on whether an entry is shown: hidden like a credential, or
    /// shown normally although it was recognised as one.
    ///
    /// How the entry is described and searched depends on it, and working that out
    /// reads the entry, so it happens where a new entry's does, behind whatever is on
    /// its way. The entry changes on the screen when that is done.
    func setHidden(_ hidden: Bool, for id: ClipboardEntry.ID) {
        guard var entry = history.entries.first(where: { $0.id == id }), entry.isHidden != hidden else {
            return
        }
        entry.isHiddenByUser = hidden
        let home = environment.home
        environment.inBackground { [environment] in
            let facts = ClipboardFacts.make(entry, home: home)
            environment.onMain { [weak self] in
                guard let self else {
                    return
                }
                var found = false
                self.change(adding: [id: facts]) { found = $0.setHidden(hidden, id: id) }
                if found {
                    self.environment.log(hidden ? "one entry hidden by hand" : "one entry shown by hand")
                }
            }
        }
    }

    /// Pins the entry, or lets go of it if it is pinned.
    @discardableResult
    func togglePin(_ id: ClipboardEntry.ID) -> ClipboardHistory.PinResult {
        var result = ClipboardHistory.PinResult.notFound
        change { result = $0.togglePin(id: id) }
        switch result {
        case .pinned: environment.log("one entry pinned; \(history.pinnedCount) pinned")
        case .unpinned: environment.log("one entry no longer pinned; \(history.pinnedCount) pinned")
        case .tooMany: environment.log("not pinned: the pinned entries would be over the history's limits")
        case .notFound: break
        }
        return result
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
