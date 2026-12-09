import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Reads the text in a picture with the text recognition that ships with macOS (Vision).
/// It runs on this Mac and nowhere else: nothing is sent anywhere, and nothing but the
/// system's own frameworks is involved.
///
/// Recognition takes from a tenth of a second to a few seconds, so it is called off the
/// main thread. What is recognised is never logged; callers log how many lines came out
/// and how long it took.
enum TextRecognizer {
    enum Failure: Error {
        /// The file holds no picture: a recording, or something that cannot be read.
        case notAPicture
    }

    /// The text in a picture file, one line of the picture per line. Empty when the
    /// picture shows no text.
    static func text(in file: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw Failure.notAPicture
        }
        return try text(in: image)
    }

    static func text(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        // Vision hands the lines back in reading order; the best reading of each is taken.
        return join((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    /// The lines as one text: each without space around it, the empty ones left out, and
    /// no line break at the end.
    static func join(_ lines: [String]) -> String {
        lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func lineCount(of text: String) -> Int {
        text.isEmpty ? 0 : text.components(separatedBy: "\n").count
    }
}
