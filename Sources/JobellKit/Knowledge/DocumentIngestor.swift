import CoreGraphics
import Foundation
import PDFKit
#if canImport(AppKit)
import AppKit
#endif

public enum IngestError: Error, LocalizedError {
    case unreadable(String)
    case noTextFound(String)
    /// Slides and Pages files need the app that made them; macOS cannot read them without it.
    case exportFirst(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "Could not open \(name)."
        case .noTextFound(let name):
            // Brief 10: say so rather than indexing an empty document that silently
            // matches nothing forever.
            return "No text could be read from \(name), not even by reading its pages as images."
        case .exportFirst(let name):
            return "\(name) can only be read by the app that made it. Export it as a PDF and add that instead."
        case .unsupported(let name):
            return "\(name) is not a format Jobell reads. PDF, Word, rich text, plain text, Markdown and images all work."
        }
    }
}

/// Reads a user document into plain text. The original file is never modified (brief 0.5).
public struct DocumentIngestor: Sendable {
    public init() {}

    /// Read as text directly.
    static let textExtensions: Set<String> = ["txt", "md", "markdown"]
    /// Read through the system's rich-text importer: Word, RTF, OpenDocument, web pages.
    static let richTextExtensions: Set<String> = ["docx", "doc", "rtf", "rtfd", "odt", "html", "htm", "webarchive"]
    /// Read with OCR.
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif"]
    /// Accepted by the picker so the user is told what to do, rather than left with a greyed-out
    /// file and no reason.
    public static let exportFirstExtensions: Set<String> = ["pptx", "ppt", "key", "pages", "numbers", "xlsx"]

    public static let supportedExtensions: Set<String> = Set(["pdf"])
        .union(textExtensions).union(richTextExtensions).union(imageExtensions)

    /// Page boundary marker. Deliberately not a control character: Swift's `.newlines` set
    /// includes form feed, so a form-feed marker is consumed as a line separator and can never
    /// be matched again.
    public static let pageMarkerPrefix = "<<<PAGE "

    /// Reads the formats that need no OCR. `extractTextReadingImages` is the full reader; this
    /// stays synchronous for the resume parser, which wants a document's own text layer.
    public func extractText(from url: URL) throws -> String {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return try Self.extractPDF(url) }
        if Self.textExtensions.contains(ext) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                throw IngestError.unreadable(name)
            }
            return text
        }
        if Self.richTextExtensions.contains(ext) { return try Self.extractRichText(url) }
        if Self.exportFirstExtensions.contains(ext) { throw IngestError.exportFirst(name) }
        throw IngestError.unsupported(name)
    }

    /// Everything `extractText` reads, plus images and PDFs whose pages are pictures of text.
    ///
    /// A portfolio exported from a design tool often has its lettering converted to outlines,
    /// and was skipped as having no text. Its pages are now rendered and read with the same OCR
    /// the posting screenshots use.
    public func extractTextReadingImages(from url: URL) async throws -> String {
        let ext = url.pathExtension.lowercased()
        if Self.imageExtensions.contains(ext) {
            do {
                return try await ScreenshotOCR.recognizeText(at: url)
            } catch {
                throw IngestError.noTextFound(url.lastPathComponent)
            }
        }
        if ext == "pdf" {
            do {
                return try Self.extractPDF(url)
            } catch IngestError.noTextFound {
                return try await Self.recognizePDFPages(url)
            }
        }
        return try extractText(from: url)
    }

    static func extractRichText(_ url: URL) throws -> String {
        #if canImport(AppKit)
        guard let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else {
            throw IngestError.unreadable(url.lastPathComponent)
        }
        let text = attributed.string
        guard text.filter(\.isLetter).count >= 20 else { throw IngestError.noTextFound(url.lastPathComponent) }
        return text
        #else
        throw IngestError.unsupported(url.lastPathComponent)
        #endif
    }

    /// Scale for rendering a page before OCR. At 1x, body text on an A4 page is too small for
    /// accurate recognition.
    static let ocrScale: CGFloat = 2

    static func recognizePDFPages(_ url: URL) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw IngestError.unreadable(url.lastPathComponent) }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let image = render(page) else { continue }
            let text = (try? await ScreenshotOCR.recognizeText(in: image)) ?? ""
            pages.append("\(pageMarkerPrefix)\(index + 1)\n" + text)
        }
        let joined = pages.joined(separator: "\n")
        guard joined.filter(\.isLetter).count >= 100 else {
            throw IngestError.noTextFound(url.lastPathComponent)
        }
        return joined
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let width = Int(bounds.width * ocrScale), height = Int(bounds.height * ocrScale)
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: ocrScale, y: ocrScale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    /// Page breaks are kept as markers because in a portfolio one page is usually one project,
    /// which makes them real semantic boundaries for the chunker rather than layout noise.
    static func extractPDF(_ url: URL) throws -> String {
        guard let document = PDFDocument(url: url) else {
            throw IngestError.unreadable(url.lastPathComponent)
        }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            let text = document.page(at: index)?.string ?? ""
            pages.append("\(Self.pageMarkerPrefix)\(index + 1)\n" + text)
        }
        let joined = pages.joined(separator: "\n")
        guard joined.filter(\.isLetter).count >= 100 else {
            throw IngestError.noTextFound(url.lastPathComponent)
        }
        return joined
    }

    /// Reads the clickable links out of a PDF, pairing each url with the words it sits on.
    ///
    /// Text extraction does not carry them: a link is an annotation with a rectangle, separate
    /// from the text stream. Without reading them, a resume imported from PDF loses every
    /// "(More Info)" and "(Certificate)" it had, which is most of what makes a portfolio
    /// checkable.
    public static func extractLinks(from url: URL) -> [ResumeDocument.Link] {
        guard url.pathExtension.lowercased() == "pdf",
              let document = PDFDocument(url: url) else { return [] }

        var found: [ResumeDocument.Link] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations {
                guard let action = annotation.action as? PDFActionURL,
                      let target = action.url?.absoluteString else { continue }
                // The label is whatever text the annotation's rectangle covers.
                let label = page.selection(for: annotation.bounds)?.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !label.isEmpty else { continue }
                found.append(.init(label: label, url: target))
            }
        }
        return found
    }

    /// Guesses the kind from the filename so ingestion needs no prompting, and the user can
    /// correct it later. A wrong guess costs nothing: kind is not used to filter evidence.
    public static func inferKind(from filename: String) -> DocumentKind {
        let name = filename.lowercased()
        if name.contains("resume") || name.contains("cv") { return .resume }
        if name.contains("portfolio") || name.contains("project") { return .project }
        if name.contains("transcript") || name.contains("transkrip") { return .transcript }
        if name.contains("certificate") || name.contains("sertifikat") { return .certificate }
        return .other
    }
}
