import CoreGraphics
import Foundation
import Vision

public enum OCRError: Error, LocalizedError {
    case cannotLoadImage(URL)
    case noTextFound

    public var errorDescription: String? {
        switch self {
        case .cannotLoadImage(let url):
            return "Could not read an image at \(url.path)."
        case .noTextFound:
            // Brief 10: fail loudly. Never hand back an empty string as if it were a result.
            return "No text was recognized in this screenshot. Try a sharper capture, or paste the posting text instead."
        }
    }
}

/// The `ocrJobScreenshot` tool (brief 5). Deterministic: it runs Vision and returns text.
/// It never calls a language model.
public enum ScreenshotOCR {
    /// Postings mix Indonesian and English, and technical terms stay English either way (brief 10).
    static let languages = ["en-US", "id-ID"]

    /// A posting that does not fit one screen arrives as a carousel of screenshots (brief 1, 19).
    /// They are read in the order given and joined into one document, because the extractor and
    /// the eligibility classifier both need the whole posting: a work-authorization requirement
    /// sitting in the last screenshot is exactly the signal that must not be lost.
    public static func recognizeText(at urls: [URL]) async throws -> String {
        guard !urls.isEmpty else { throw OCRError.noTextFound }
        if urls.count == 1 { return try await recognizeText(at: urls[0]) }

        var parts: [String] = []
        for url in urls {
            do {
                parts.append(try await recognizeText(at: url))
            } catch OCRError.noTextFound {
                // One blank screenshot in a carousel is not a reason to lose the rest.
                continue
            }
        }
        guard !parts.isEmpty else { throw OCRError.noTextFound }
        return parts.joined(separator: "\n\n")
    }

    public static func recognizeText(at url: URL) async throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw OCRError.cannotLoadImage(url)
        }
        return try await recognizeText(in: image)
    }

    public static func recognizeText(in image: CGImage) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
        request.usesLanguageCorrection = true

        let observations = try await request.perform(on: image)
        let text = readingOrder(observations)
        guard !text.isEmpty else { throw OCRError.noTextFound }
        return text
    }

    /// Vision returns observations unordered. Restoring reading order matters here because
    /// a work-authorization requirement is usually the last line of the posting (brief 12),
    /// and scrambled lines would bury it mid-text.
    private static func readingOrder(_ observations: [RecognizedTextObservation]) -> String {
        var lines: [(y: Double, x: Double, text: String)] = []
        for obs in observations {
            let box = obs.boundingBox
            let y = Double(box.origin.y + box.height / 2)
            let x = Double(box.origin.x)
            lines.append((y: y, x: x, text: obs.transcript))
        }
        // Normalized coordinates put the origin at bottom-left, so a larger y is higher up.
        lines.sort { $0.y == $1.y ? $0.x < $1.x : $0.y > $1.y }
        let joined = lines.map(\.text).joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
