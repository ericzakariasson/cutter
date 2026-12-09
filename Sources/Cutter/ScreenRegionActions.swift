import AppKit
import CutterCore

/// macOS's own screenshot tool, asked to let the user select a part of the screen:
/// `screencapture -i -x <file>`. `-i` is the selection, with the crosshair the user
/// knows from ⇧⌘4; `-x` leaves out the shutter sound. Escape cancels, and then the tool
/// writes nothing.
///
/// The tool does the capturing, not Cutter, and macOS decides what it may capture: it
/// can ask for Screen Recording access for Cutter the first time.
enum ScreenRegionCapture {
    static let tool = URL(fileURLWithPath: "/usr/sbin/screencapture")

    static func arguments(for file: URL) -> [String] {
        ["-i", "-x", file.path]
    }

    /// Runs the tool. `completion` is called on the main thread, with whether the tool
    /// left a picture in the file.
    static func run(into file: URL, then completion: @escaping (Bool) -> Void) {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments(for: file)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            let wrote = holdsSomething(file)
            DispatchQueue.main.async {
                completion(wrote)
            }
        }
        do {
            try process.run()
        } catch {
            NSLog("Cutter: screen region: the screenshot tool did not start (%@ %ld)", (error as NSError).domain, (error as NSError).code)
            DispatchQueue.main.async {
                completion(false)
            }
        }
    }

    static func holdsSomething(_ file: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        return size > 0
    }
}

/// The two actions that begin with selecting a part of the screen: copying the text in
/// it, and saving it as a screenshot that opens in Markup at once.
///
/// For the text, the selection is captured into a file in a folder of its own that only
/// this user can read, and the folder is removed as soon as the text has been read, as
/// it is when the selection is cancelled or anything fails. The text goes to the
/// clipboard and nowhere else. The log gets outcomes, counts and times.
final class ScreenRegionActions {
    enum Outcome: Equatable {
        /// Another selection is still on screen; this one was not begun.
        case busy
        case cancelled
        case copiedText(lines: Int)
        case noText
        case failed
        /// A screenshot was saved and handed to Markup.
        case captured
    }

    /// Everything the actions do to the world, replaceable in tests.
    struct Environment {
        /// Makes a new, empty folder that only this user can read.
        var makePrivateFolder: () throws -> URL = {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("Cutter-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return folder
        }
        /// Lets the user select a part of the screen into the file, and says on the
        /// main thread whether a picture was written.
        var capture: (URL, @escaping (Bool) -> Void) -> Void = { ScreenRegionCapture.run(into: $0, then: $1) }
        var recognizeText: (URL) throws -> String = { try TextRecognizer.text(in: $0) }
        var copyText: (String) -> Void = { ScreenshotClipboard.copy(text: $0) }
        /// Removes the folder the selection was captured into, with what is in it.
        var remove: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
        var inBackground: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }
        var onMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
        /// The screenshot folder and file-name prefix macOS is set to.
        var location: () -> (folder: URL, namePrefix: String?) = { ScreenshotLocation.current() }
        var now: () -> Date = { Date() }
        var fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
        /// Marks the file as a screenshot, the way macOS marks its own.
        var markAsScreenCapture: (URL) -> Void = { try? ScreenshotFinder.markAsScreenCapture($0) }
        /// Opens the picture for marking up. Set by the app delegate.
        var markUp: (URL) -> Void = { NSWorkspace.shared.open($0) }
        /// Called on the main thread with how an action ended. By default a beep when
        /// the user is left without what was asked for; a cancelled selection is silent.
        var finished: (Outcome) -> Void = { outcome in
            if outcome == .noText || outcome == .failed {
                NSSound.beep()
            }
        }
        var log: (String) -> Void = { NSLog("Cutter: screen region: %@", $0) }
    }

    var environment: Environment
    /// One selection at a time: the screenshot tool has the whole screen while it is up.
    private(set) var isCapturing = false

    init(environment: Environment = Environment()) {
        self.environment = environment
    }

    /// Lets the user select a part of the screen and copies the text in it.
    func copyTextFromScreenRegion() {
        guard begin() else {
            return
        }
        let environment = self.environment
        let folder: URL
        do {
            folder = try environment.makePrivateFolder()
        } catch {
            end(.failed, "text: no folder to capture into (\(Self.describe(error)))")
            return
        }
        let file = folder.appendingPathComponent("region.png")
        environment.capture(file) { [weak self] wrote in
            guard wrote else {
                environment.remove(folder)
                self?.end(.cancelled, "text: nothing selected")
                return
            }
            let began = environment.now()
            environment.inBackground {
                let result = Result { try environment.recognizeText(file) }
                // The picture has been read and is of no further use.
                environment.remove(folder)
                environment.onMain {
                    let milliseconds = Int((environment.now().timeIntervalSince(began) * 1000).rounded())
                    switch result {
                    case .success(let text) where !text.isEmpty:
                        environment.copyText(text)
                        let lines = TextRecognizer.lineCount(of: text)
                        self?.end(.copiedText(lines: lines), "text: copied \(lines) line(s), read in \(milliseconds) ms")
                    case .success:
                        self?.end(.noText, "text: none found, read in \(milliseconds) ms")
                    case .failure(let error):
                        self?.end(.failed, "text: could not be read (\(Self.describe(error)))")
                    }
                }
            }
        }
    }

    /// Lets the user select a part of the screen, saves it where macOS saves
    /// screenshots, under a name like theirs, and opens it in Markup.
    func captureAndMarkUp() {
        guard begin() else {
            return
        }
        let environment = self.environment
        let location = environment.location()
        let name = CaptureName.fileName(prefix: location.namePrefix, date: environment.now()) { name in
            environment.fileExists(location.folder.appendingPathComponent(name))
        }
        let file = location.folder.appendingPathComponent(name)
        environment.capture(file) { [weak self] wrote in
            guard wrote else {
                self?.end(.cancelled, "capture: nothing selected")
                return
            }
            environment.markAsScreenCapture(file)
            self?.end(.captured, "capture: 1 screenshot saved; opening Markup")
            environment.markUp(file)
        }
    }

    private func begin() -> Bool {
        guard !isCapturing else {
            environment.log("a selection is already on screen")
            environment.finished(.busy)
            return false
        }
        isCapturing = true
        return true
    }

    private func end(_ outcome: Outcome, _ line: String) {
        isCapturing = false
        environment.log(line)
        environment.finished(outcome)
    }

    /// The kind of error, never its words: those can name a file.
    private static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}
