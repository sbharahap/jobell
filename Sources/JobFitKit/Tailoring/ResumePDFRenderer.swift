import CoreGraphics
import CoreText
import Foundation

/// Draws a `ResumeDocument` straight to PDF, with no LaTeX and nothing to install.
///
/// Three requirements shape it, in this order:
///
/// 1. **At most two pages.** Not a hope but a constraint, so the renderer measures its own
///    output and tightens until it fits, or says plainly that it cannot.
/// 2. **Machine readable.** Real text in one column, drawn in document order. An applicant
///    tracking system reads the text stream, so there is nothing here that can make the visual
///    order differ from it: no columns, no tables, no text boxes.
/// 3. **Readable by a person.** Which mostly means restraint: one family, few sizes, and space
///    between sections that survives the tightening in point 1.
public struct ResumePDFRenderer: Sendable {
    public struct Style: Sendable {
        public var pageSize: CGSize
        public var margin: CGFloat
        public var bodySize: CGFloat
        public var leadingMultiple: CGFloat
        public var sectionSpacing: CGFloat

        /// A4, since the user is applying from Indonesia and most of the world uses it. Every
        /// tracking system reads either size.
        public static let a4 = Style(
            pageSize: CGSize(width: 595, height: 842),
            margin: 44, bodySize: 10, leadingMultiple: 1.18, sectionSpacing: 9
        )

        /// One step tighter, for when two pages is not quite enough.
        func tightened() -> Style {
            Style(
                pageSize: pageSize,
                margin: max(32, margin - 3),
                bodySize: max(8.2, bodySize - 0.4),
                leadingMultiple: max(1.04, leadingMultiple - 0.03),
                sectionSpacing: max(4, sectionSpacing - 1)
            )
        }
    }

    public enum RenderError: Error, LocalizedError {
        case doesNotFit(pages: Int, maxPages: Int)

        public var errorDescription: String? {
            switch self {
            case .doesNotFit(let pages, let maxPages):
                return "This resume still needs \(pages) pages at the smallest readable size, and the limit is \(maxPages). Shorten or remove some bullets, then export again."
            }
        }
    }

    public let maxPages: Int

    public init(maxPages: Int = 2) {
        self.maxPages = maxPages
    }

    /// Renders at the largest style that fits the page limit.
    ///
    /// Tightening rather than truncating: cutting content to fit would drop things the user
    /// chose to keep, silently, which is the failure this project rejects everywhere else.
    public func render(_ document: ResumeDocument) throws -> Data {
        var style = Style.a4
        for _ in 0..<10 {
            let attributed = Self.attributedResume(document, style: style)
            let pages = Self.pageCount(attributed, style: style)
            if pages <= maxPages {
                return Self.pdf(attributed, style: style)
            }
            style = style.tightened()
        }
        let attributed = Self.attributedResume(document, style: style)
        throw RenderError.doesNotFit(pages: Self.pageCount(attributed, style: style), maxPages: maxPages)
    }

    /// How many pages this document needs at a given style, for a UI that wants to warn before
    /// the user reaches the export button.
    public func pageCount(_ document: ResumeDocument, style: Style = .a4) -> Int {
        Self.pageCount(Self.attributedResume(document, style: style), style: style)
    }

    // MARK: - Text

    static func font(_ size: CGFloat, bold: Bool = false) -> CTFont {
        // Helvetica is present on every Apple platform and is one of the families parsers are
        // reliably trained on. An unusual face can turn selectable text into something a
        // parser mis-reads.
        CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
    }

    static func paragraphStyle(
        leading: CGFloat,
        spacingBefore: CGFloat = 0,
        firstLineIndent: CGFloat = 0,
        headIndent: CGFloat = 0,
        rightTabAt: CGFloat? = nil
    ) -> CTParagraphStyle {
        var settings: [CTParagraphStyleSetting] = []
        var minLine = leading, maxLine = leading, before = spacingBefore
        var first = firstLineIndent, head = headIndent

        withUnsafeBytes(of: &minLine) { _ in }
        settings.append(CTParagraphStyleSetting(
            spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: &minLine))
        settings.append(CTParagraphStyleSetting(
            spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: &maxLine))
        settings.append(CTParagraphStyleSetting(
            spec: .paragraphSpacingBefore, valueSize: MemoryLayout<CGFloat>.size, value: &before))
        settings.append(CTParagraphStyleSetting(
            spec: .firstLineHeadIndent, valueSize: MemoryLayout<CGFloat>.size, value: &first))
        settings.append(CTParagraphStyleSetting(
            spec: .headIndent, valueSize: MemoryLayout<CGFloat>.size, value: &head))

        var tabs: CFArray?
        if let position = rightTabAt {
            // A right tab stop puts the dates at the margin while keeping heading and date in
            // one paragraph, so the text stream stays linear.
            let stop = CTTextTabCreate(.right, Double(position), nil)
            tabs = [stop] as CFArray
        }
        if var tabs {
            settings.append(CTParagraphStyleSetting(
                spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: &tabs))
        }
        return CTParagraphStyleCreate(settings, settings.count)
    }

    static func attributedResume(_ document: ResumeDocument, style: Style) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let width = style.pageSize.width - style.margin * 2
        let leading = style.bodySize * style.leadingMultiple

        func append(_ text: String, font: CTFont, paragraph: CTParagraphStyle) {
            out.append(NSAttributedString(string: text + "\n", attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
            ]))
        }

        append(document.name,
               font: font(style.bodySize * 1.9, bold: true),
               paragraph: paragraphStyle(leading: style.bodySize * 2.2))

        if !document.contactLines.isEmpty {
            // One line, separated by a middle dot: contact details on separate lines waste the
            // vertical space the two-page limit needs.
            append(document.contactLines.joined(separator: "  \u{00B7}  "),
                   font: font(style.bodySize * 0.95),
                   paragraph: paragraphStyle(leading: leading, spacingBefore: 1))
        }

        for section in document.sections {
            append(section.title.uppercased(),
                   font: font(style.bodySize * 1.05, bold: true),
                   paragraph: paragraphStyle(leading: leading * 1.1, spacingBefore: style.sectionSpacing))

            for block in section.blocks {
                switch block {
                case .paragraph(let text):
                    append(text, font: font(style.bodySize),
                           paragraph: paragraphStyle(leading: leading, spacingBefore: 2))

                case .labelled(let label, let value):
                    // Label and value in one paragraph, so they cannot be separated in the
                    // text stream the way a two-column table separates them.
                    let paragraph = paragraphStyle(leading: leading, spacingBefore: 1, headIndent: 8)
                    let line = NSMutableAttributedString(
                        string: label + ": ",
                        attributes: [
                            kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize, bold: true),
                            kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
                        ])
                    line.append(NSAttributedString(string: value + "\n", attributes: [
                        kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize),
                        kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
                    ]))
                    out.append(line)

                case .entry(let entry):
                    let paragraph = paragraphStyle(leading: leading, spacingBefore: 4, rightTabAt: width)
                    let heading = NSMutableAttributedString(
                        string: entry.heading,
                        attributes: [
                            kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize, bold: true),
                            kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
                        ])
                    if let dates = entry.dates {
                        heading.append(NSAttributedString(string: "\t" + dates, attributes: [
                            kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize * 0.95),
                            kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
                        ]))
                    }
                    heading.append(NSAttributedString(string: "\n"))
                    out.append(heading)

                    if let subheading = entry.subheading {
                        append(subheading, font: font(style.bodySize * 0.98),
                               paragraph: paragraphStyle(leading: leading))
                    }
                    for bullet in entry.bullets {
                        // A real bullet character and a hanging indent. Parsers handle "\u{2022} "
                        // as a list marker; a drawn shape would be invisible to them.
                        append("\u{2022}  " + bullet.text,
                               font: font(style.bodySize),
                               paragraph: paragraphStyle(leading: leading, spacingBefore: 1,
                                                         headIndent: style.bodySize * 1.2))
                    }
                }
            }
        }
        return out
    }

    // MARK: - Pagination

    static func textFrame(_ style: Style) -> CGRect {
        CGRect(x: style.margin, y: style.margin,
               width: style.pageSize.width - style.margin * 2,
               height: style.pageSize.height - style.margin * 2)
    }

    static func pageCount(_ attributed: NSAttributedString, style: Style) -> Int {
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let bounds = textFrame(style)
        var start = 0
        var pages = 0
        while start < attributed.length, pages < 50 {
            let path = CGPath(rect: bounds, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length == 0 { break }
            start += visible.length
            pages += 1
        }
        return pages
    }

    static func pdf(_ attributed: NSAttributedString, style: Style) -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: style.pageSize)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return Data() }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let bounds = textFrame(style)
        var start = 0

        while start < attributed.length {
            context.beginPDFPage(nil)
            let path = CGPath(rect: bounds, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visible.length == 0 { break }
            start += visible.length
        }
        context.closePDF()
        return data as Data
    }
}
