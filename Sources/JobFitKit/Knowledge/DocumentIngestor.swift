import Foundation
import PDFKit

public enum IngestError: Error, LocalizedError {
    case unreadable(String)
    case noTextFound(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "Could not open \(name)."
        case .noTextFound(let name):
            // Brief 10: say so rather than indexing an empty document that silently
            // matches nothing forever.
            return "No text could be read from \(name). If it is a scan or a set of images, the text layer is missing."
        }
    }
}

/// Reads a user document into plain text. The original file is never modified (brief 0.5).
public struct DocumentIngestor: Sendable {
    public init() {}

    public static let supportedExtensions: Set<String> = ["pdf", "txt", "md", "markdown"]

    /// Page boundary marker. Deliberately not a control character: Swift's `.newlines` set
    /// includes form feed, so a form-feed marker is consumed as a line separator and can never
    /// be matched again.
    public static let pageMarkerPrefix = "<<<PAGE "

    public func extractText(from url: URL) throws -> String {
        switch url.pathExtension.lowercased() {
        case "pdf":
            return try Self.extractPDF(url)
        case "txt", "md", "markdown":
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                throw IngestError.unreadable(url.lastPathComponent)
            }
            return text
        default:
            throw IngestError.unreadable(url.lastPathComponent)
        }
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
