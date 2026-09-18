import AppKit
import CoreText
import Foundation
import PDFKit
import Testing
@testable import JobellKit

/// The formats a portfolio actually arrives in (brief 3, 10).
///
/// Reported by the user: a portfolio could not be added. The picker accepted PDF, plain text and
/// Markdown only, so a Word document or an image was greyed out with no reason given; a folder
/// holding one had it filtered out before the report was built, so it was never named; and a PDF
/// exported from a design tool with its lettering as outlines was skipped for having no text.
@Suite("Document formats")
struct DocumentFormatTests {
    let sentence = "Built a YOLO detector in PyTorch achieving 92 percent mAP for PPE detection"

    func temporaryURL(_ ext: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("doc-\(UUID().uuidString).\(ext)")
    }

    /// Drawn with Core Graphics, not NSImage.lockFocus: tests run in parallel off the main thread
    /// and AppKit drawing there crashed the test process with signal 11.
    func cgImage(of lines: [String]) -> CGImage {
        let width = 1600, height = 90 * lines.count + 60
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 40, nil)
        for (index, line) in lines.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ])
            context.textPosition = CGPoint(x: 30, y: height - 80 - index * 90)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return context.makeImage()!
    }

    var projectPage: [String] {
        [sentence, "Deployed the model on edge devices for three factories",
         "Tracked violations over two months of camera footage"]
    }

    @Test("a Word document is read")
    func wordIsRead() async throws {
        let url = temporaryURL("docx")
        let data = try NSAttributedString(string: sentence).data(
            from: NSRange(location: 0, length: sentence.count),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try data.write(to: url)
        #expect(try await DocumentIngestor().extractTextReadingImages(from: url).contains("YOLO detector"))
    }

    @Test("a rich text document is read")
    func richTextIsRead() async throws {
        let url = temporaryURL("rtf")
        let data = try NSAttributedString(string: sentence).data(
            from: NSRange(location: 0, length: sentence.count),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: url)
        #expect(try await DocumentIngestor().extractTextReadingImages(from: url).contains("YOLO detector"))
    }

    @Test("an image is read with OCR")
    func imageIsRead() async throws {
        let url = temporaryURL("png")
        let rep = NSBitmapImageRep(cgImage: cgImage(of: [sentence]))
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        #expect(try await DocumentIngestor().extractTextReadingImages(from: url).contains("YOLO"))
    }

    /// The design-tool portfolio: pages that are pictures of text.
    @Test("a PDF with no text layer is read with OCR instead of skipped")
    func textlessPDFIsRead() async throws {
        let url = temporaryURL("pdf")
        let document = PDFDocument()
        let page = NSImage(cgImage: cgImage(of: projectPage), size: .zero)
        document.insert(try #require(PDFPage(image: page)), at: 0)
        try #require(document.write(to: url))

        #expect(throws: IngestError.self) { try DocumentIngestor().extractText(from: url) }
        let text = try await DocumentIngestor().extractTextReadingImages(from: url)
        #expect(text.contains("YOLO"))
        // Page markers are kept, because one portfolio page is usually one project.
        #expect(text.contains(DocumentIngestor.pageMarkerPrefix))
    }

    /// Not readable without the app that made it. Named, with what to do, rather than greyed out.
    @Test("a slide deck is refused with a way forward", arguments: ["pptx", "key", "pages"])
    func slidesSayExportToPDF(_ ext: String) async throws {
        let url = temporaryURL(ext)
        try Data("not really".utf8).write(to: url)
        do {
            _ = try await DocumentIngestor().extractTextReadingImages(from: url)
            Issue.record("expected a refusal")
        } catch {
            #expect(error.localizedDescription.contains("PDF"))
        }
    }

    /// The silent drop: a folder's unsupported file never reached the skipped list.
    @Test("an unsupported file inside a chosen folder is kept for the report, not filtered away")
    func folderKeepsUnsupportedFiles() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["resume.pdf", "portfolio.pptx", ".DS_Store"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let names = KnowledgeIndexer.expand([folder]).map(\.lastPathComponent)
        #expect(names.contains("portfolio.pptx"))
        #expect(!names.contains(".DS_Store"))
    }
}
