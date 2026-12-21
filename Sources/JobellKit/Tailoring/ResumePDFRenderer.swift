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

    /// Marks the lines that get a rule drawn under them. A custom attribute rather than an
    /// underline, because an underline would only span the words: a section rule runs the width
    /// of the text column.
    static let sectionRuleKey = NSAttributedString.Key("JobellSectionRule")
    /// Marks a run whose rect becomes a clickable area in the finished PDF.
    static let linkURLKey = NSAttributedString.Key("JobellLinkURL")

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
        rightTabAt: CGFloat? = nil,
        justified: Bool = false
    ) -> CTParagraphStyle {
        // CoreText keeps the setting pointers until CTParagraphStyleCreate reads them, so the
        // values have to live in storage that outlives every append, not in locals whose
        // addresses only survive the init call.
        let floats = UnsafeMutablePointer<CGFloat>.allocate(capacity: 5)
        defer { floats.deallocate() }
        floats[0] = leading          // minimumLineHeight
        floats[1] = leading          // maximumLineHeight
        floats[2] = spacingBefore    // paragraphSpacingBefore
        floats[3] = firstLineIndent  // firstLineHeadIndent
        floats[4] = headIndent       // headIndent

        var settings: [CTParagraphStyleSetting] = [
            CTParagraphStyleSetting(
                spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: floats + 0),
            CTParagraphStyleSetting(
                spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: floats + 1),
            CTParagraphStyleSetting(
                spec: .paragraphSpacingBefore, valueSize: MemoryLayout<CGFloat>.size, value: floats + 2),
            CTParagraphStyleSetting(
                spec: .firstLineHeadIndent, valueSize: MemoryLayout<CGFloat>.size, value: floats + 3),
            CTParagraphStyleSetting(
                spec: .headIndent, valueSize: MemoryLayout<CGFloat>.size, value: floats + 4),
        ]

        // Justified body text is what makes a column of prose read as a set page rather than a
        // ragged edge. CoreText leaves the last line flush left, which is right: stretching a
        // few closing words across the whole measure looks broken.
        let alignmentBox = UnsafeMutablePointer<CTTextAlignment>.allocate(capacity: 1)
        defer { alignmentBox.deallocate() }
        alignmentBox.initialize(to: justified ? .justified : .natural)
        settings.append(CTParagraphStyleSetting(
            spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignmentBox))

        let tabsBox = UnsafeMutablePointer<CFArray?>.allocate(capacity: 1)
        tabsBox.initialize(to: nil)
        defer {
            tabsBox.deinitialize(count: 1)
            tabsBox.deallocate()
        }
        if let position = rightTabAt {
            // A right tab stop puts the dates at the margin while keeping heading and date in
            // one paragraph, so the text stream stays linear.
            let stop = CTTextTabCreate(.right, Double(position), nil)
            tabsBox.pointee = [stop] as CFArray
            settings.append(CTParagraphStyleSetting(
                spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: tabsBox))
        }
        return CTParagraphStyleCreate(settings, settings.count)
    }

    /// Builds one line, marking any link labels inside it so the drawing pass can turn their
    /// rects into clickable areas.
    static func decorated(
        _ text: String,
        links: [ResumeDocument.Link],
        font: CTFont,
        paragraph: CTParagraphStyle,
        style: Style,
        newline: Bool = true
    ) -> NSAttributedString {
        let out = NSMutableAttributedString(string: text + (newline ? "\n" : ""), attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
        ])
        for link in links {
            let range = (out.string as NSString).range(of: link.label)
            guard range.location != NSNotFound else { continue }
            out.addAttributes([
                linkURLKey: link.url,
                kCTForegroundColorAttributeName as NSAttributedString.Key:
                    CGColor(red: 0.00, green: 0.42, blue: 0.96, alpha: 1),
                kCTUnderlineStyleAttributeName as NSAttributedString.Key:
                    CTUnderlineStyle.single.rawValue,
            ], range: range)
        }
        return out
    }

    /// Partitions contact lines into balanced lines so nothing overflows the page margin.
    public static func contactLinesPartitioned(_ lines: [String]) -> [[String]] {
        guard !lines.isEmpty else { return [] }
        let singleJoined = lines.joined(separator: "  \u{00B7}  ")
        if singleJoined.count <= 75 {
            return [lines]
        }
        var line1: [String] = []
        var line2: [String] = []
        for item in lines {
            let lower = item.lowercased()
            if item.contains("@") || lower.contains("linkedin") || lower.contains("github") || lower.hasPrefix("http") {
                line2.append(item)
            } else {
                line1.append(item)
            }
        }
        if line1.isEmpty { return [line2] }
        if line2.isEmpty { return [line1] }
        return [line1, line2]
    }

    static func contactLineWithLinks(_ items: [String]) -> (String, [ResumeDocument.Link]) {
        let lineText = items.joined(separator: "  \u{00B7}  ")
        var links: [ResumeDocument.Link] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("@") {
                links.append(ResumeDocument.Link(label: trimmed, url: "mailto:\(trimmed)"))
            } else if trimmed.lowercased().contains("linkedin.com") || trimmed.lowercased().contains("github.com") {
                let target = trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"
                links.append(ResumeDocument.Link(label: trimmed, url: target))
            } else if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                links.append(ResumeDocument.Link(label: trimmed, url: trimmed))
            }
        }
        return (lineText, links)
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

        out.append(NSAttributedString(string: document.name + "\n", attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize * 2.05, bold: true),
            kCTParagraphStyleAttributeName as NSAttributedString.Key:
                paragraphStyle(leading: style.bodySize * 2.3),
            kCTKernAttributeName as NSAttributedString.Key: style.bodySize * 0.03,
        ]))

        if !document.contactLines.isEmpty {
            let partitions = contactLinesPartitioned(document.contactLines)
            for (idx, lineItems) in partitions.enumerated() {
                let (lineText, lineLinks) = contactLineWithLinks(lineItems)
                let pStyle = paragraphStyle(
                    leading: leading * 0.95,
                    spacingBefore: idx == 0 ? 2 : 1.5
                )
                out.append(decorated(
                    lineText,
                    links: lineLinks,
                    font: font(style.bodySize * 0.92),
                    paragraph: pStyle,
                    style: style,
                    newline: true
                ))
            }
        }

        for section in document.sections {
            let heading = NSMutableAttributedString(
                string: section.title.uppercased() + "\n",
                attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize * 0.94, bold: true),
                    kCTForegroundColorAttributeName as NSAttributedString.Key:
                        CGColor(red: 0.00, green: 0.42, blue: 0.96, alpha: 1),
                    kCTParagraphStyleAttributeName as NSAttributedString.Key:
                        paragraphStyle(leading: leading * 1.05, spacingBefore: style.sectionSpacing),
                    // Letterspacing is what separates a heading from bold body text at this size.
                    kCTKernAttributeName as NSAttributedString.Key: style.bodySize * 0.11,
                    sectionRuleKey: true,
                ])
            // Kerning applies after every character including the last, which leaves a gap on
            // the right that made the heading look off-centre against the rule below it.
            heading.removeAttribute(
                kCTKernAttributeName as NSAttributedString.Key,
                range: NSRange(location: heading.length - 2, length: 2))
            out.append(heading)

            for block in section.blocks {
                switch block {
                case .paragraph(let text):
                    append(text, font: font(style.bodySize),
                           paragraph: paragraphStyle(leading: leading, spacingBefore: 2, justified: true))

                case .labelled(let label, let value):
                    // Label and value in one paragraph, so they cannot be separated in the
                    // text stream the way a two-column table separates them.
                    // A hanging indent so a wrapped value lines up under the first one instead
                    // of returning to the margin, which is what made the skills block look
                    // like unrelated fragments.
                    let paragraph = paragraphStyle(
                        leading: leading, spacingBefore: 1.5,
                        headIndent: style.bodySize * 5.2, justified: true)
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
                    // An entry with no heading is a bare list, and emitting its empty heading
                    // drew a blank line: the large gaps that appeared above the publication,
                    // project and certification lists.
                    if !entry.heading.isEmpty {
                        let paragraph = paragraphStyle(
                            leading: leading, spacingBefore: style.sectionSpacing * 0.55,
                            rightTabAt: width)
                        let heading = NSMutableAttributedString(attributedString: decorated(
                            entry.heading, links: entry.headingLinks,
                            font: font(style.bodySize * 1.02, bold: true),
                            paragraph: paragraph, style: style, newline: false))
                        if let dates = entry.dates {
                            heading.append(NSAttributedString(string: "\t" + dates, attributes: [
                                kCTFontAttributeName as NSAttributedString.Key: font(style.bodySize * 0.92),
                                kCTParagraphStyleAttributeName as NSAttributedString.Key: paragraph,
                            ]))
                        }
                        heading.append(NSAttributedString(string: "\n"))
                        out.append(heading)
                    }

                    if let subheading = entry.subheading {
                        append(subheading, font: font(style.bodySize * 0.98),
                               paragraph: paragraphStyle(leading: leading))
                    }
                    for bullet in entry.bullets {
                        // A real bullet character and a hanging indent. Parsers handle "\u{2022} "
                        // as a list marker; a drawn shape would be invisible to them.
                        let bulletParagraph = paragraphStyle(
                            leading: leading, spacingBefore: 1.5,
                            headIndent: style.bodySize * 1.45, justified: true)
                        out.append(decorated(
                            "\u{2022}  " + bullet.text, links: bullet.links,
                            font: font(style.bodySize), paragraph: bulletParagraph, style: style))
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

    /// Draws a hairline the width of the column under each section heading.
    ///
    /// Positioned from the laid-out line origins rather than guessed, so it stays correct when
    /// the tightening ladder changes sizes, and it lands on the right page automatically.
    static func drawSectionRules(
        _ frame: CTFrame, in context: CGContext, bounds: CGRect, attributed: NSAttributedString
    ) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        // Line origins come back relative to the path's bounding box, not the page: the first
        // line of a frame inset by 44pt reports y near the frame height, not near the page top.
        // CTFrameDraw applies that offset itself, and drawing by hand does not, so every rule
        // landed 44pt low and struck through a paragraph four lines below its heading.
        let offset = bounds.origin

        context.saveGState()
        // Darker and thicker than the first attempt, which was a 0.5pt line at 28% grey and
        // effectively invisible on screen, and set further below the baseline so it reads as a
        context.setStrokeColor(CGColor(red: 0.00, green: 0.42, blue: 0.96, alpha: 0.40))
        context.setLineWidth(0.8)
        for (index, line) in lines.enumerated() {
            let range = CTLineGetStringRange(line)
            guard range.length > 0, range.location < attributed.length else { continue }
            guard attributed.attribute(sectionRuleKey, at: range.location, effectiveRange: nil) != nil
            else { continue }
            var descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, nil)
            let y = (origins[index].y + offset.y - descent - 3.5).rounded() + 0.5
            context.move(to: CGPoint(x: bounds.minX, y: y))
            context.addLine(to: CGPoint(x: bounds.maxX, y: y))
        }
        context.strokePath()
        context.restoreGState()
    }

    /// Turns marked link runs into clickable areas in the finished PDF.
    ///
    /// Rects come from the laid-out runs rather than being estimated, so a link stays on its
    /// words when the tightening ladder changes sizes or a line wraps differently.
    static func addLinkAnnotations(
        _ frame: CTFrame, in context: CGContext, bounds: CGRect, attributed: NSAttributedString
    ) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        // Same correction as the rules: these origins are relative to the path box.
        let frameOrigin = bounds.origin

        for (lineIndex, line) in lines.enumerated() {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)

            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let url = attributes[linkURLKey] as? String,
                      let target = URL(string: url) else { continue }
                let range = CTRunGetStringRange(run)
                let start = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(
                    line, range.location + range.length, nil)
                let rect = CGRect(
                    x: origins[lineIndex].x + frameOrigin.x + start,
                    y: origins[lineIndex].y + frameOrigin.y - descent,
                    width: end - start,
                    height: ascent + descent)
                context.setURL(target as CFURL, for: rect)
            }
        }
        _ = attributed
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
            drawSectionRules(frame, in: context, bounds: bounds, attributed: attributed)
            addLinkAnnotations(frame, in: context, bounds: bounds, attributed: attributed)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visible.length == 0 { break }
            start += visible.length
        }
        context.closePDF()
        return data as Data
    }
}
