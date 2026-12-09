import AppKit
import Testing

@testable import Cutter
import CutterCore

/// Pictures of made-up text, drawn here: black letters on white, as a screenshot of a
/// document has them. No picture of anything real is involved.
enum MadeUpTextPicture {
    static let lines = ["Seven green apples", "Window 42 moved left", "Paste the second line"]

    static func bitmap(showing lines: [String], width: Int = 1000, lineHeight: Int = 90) throws -> NSBitmapImageRep {
        let height = max(lines.count, 1) * lineHeight + 60
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let graphics = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "Helvetica", size: 44) ?? NSFont.systemFont(ofSize: 44),
            .foregroundColor: NSColor.black,
        ]
        for (index, line) in lines.enumerated() {
            let y = CGFloat(height - 30 - (index + 1) * lineHeight) + 20
            (line as NSString).draw(at: NSPoint(x: 40, y: y), withAttributes: attributes)
        }
        graphics.flushGraphics()
        return bitmap
    }

    static func image(showing lines: [String]) throws -> CGImage {
        try #require(bitmap(showing: lines).cgImage)
    }

    static func png(showing lines: [String]) throws -> Data {
        try #require(bitmap(showing: lines).representation(using: .png, properties: [:]))
    }
}

/// These run the text recognition that ships with macOS, for real, on pictures drawn
/// in the test. Nothing is read from the screen, a folder of the user's or the clipboard.
@Suite struct TextRecognizerTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func theTextInAPictureIsReadLineByLine() throws {
        let text = try TextRecognizer.text(in: MadeUpTextPicture.image(showing: MadeUpTextPicture.lines))
        #expect(text == MadeUpTextPicture.lines.joined(separator: "\n"))
        #expect(TextRecognizer.lineCount(of: text) == 3)
    }

    @Test func aPictureFileIsReadTheSameWay() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Sample.png")
        try MadeUpTextPicture.png(showing: ["Cutter keeps this on the Mac"]).write(to: file)

        #expect(try TextRecognizer.text(in: file) == "Cutter keeps this on the Mac")
    }

    @Test func aPictureWithoutTextGivesNoText() throws {
        let text = try TextRecognizer.text(in: MadeUpTextPicture.image(showing: []))
        #expect(text == "")
        #expect(TextRecognizer.lineCount(of: text) == 0)
    }

    /// A recording is not a picture, and neither is a file that holds something else or
    /// one that is not there. That is an error to the caller, never a crash or a guess.
    @Test func whatIsNotAPictureIsRefused() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("Recording.mov")
        try SampleMovie.write(to: movie)
        let notes = folder.appendingPathComponent("Notes.png")
        try Data("made-up notes".utf8).write(to: notes)

        for file in [movie, notes, folder.appendingPathComponent("Missing.png")] {
            #expect(throws: TextRecognizer.Failure.notAPicture) {
                _ = try TextRecognizer.text(in: file)
            }
        }
    }

    @Test func linesAreJoinedWithoutSpaceAroundThemOrEmptyOnes() {
        #expect(TextRecognizer.join(["  First line ", "", "Second line\n", "   ", "Third"]) == "First line\nSecond line\nThird")
        #expect(TextRecognizer.join([]) == "")
        #expect(TextRecognizer.join([" ", "\n"]) == "")
        #expect(TextRecognizer.lineCount(of: "one\ntwo") == 2)
    }
}
