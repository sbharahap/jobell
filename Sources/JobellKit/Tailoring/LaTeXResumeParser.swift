import Foundation

/// Reads a LaTeX resume into `ResumeDocument`.
///
/// Not a LaTeX implementation, and not trying to be. It recognises the handful of constructs
/// resume classes actually use and strips the rest of the markup to plain text, because what
/// the renderer needs is the words and their order.
public struct LaTeXResumeParser: Sendable {
    public init() {}

    public func parse(_ source: String) -> ResumeDocument {
        ResumeDocument(
            name: Self.firstArgument(of: "name", in: source) ?? "",
            contactLines: Self.contactLines(in: source),
            sections: Self.sections(in: source)
        )
    }

    // MARK: - Header

    static func contactLines(in source: String) -> [String] {
        var lines: [String] = []
        var searchStart = source.startIndex
        while let range = source.range(of: "\\address{", range: searchStart..<source.endIndex) {
            guard let closing = ResumeTemplate.matchingBrace(in: source, openingAfter: range.upperBound) else {
                break
            }
            // \\ inside an address separates fields on one printed line; each becomes its own
            // line so the text stream stays one item per line.
            for part in String(source[range.upperBound..<closing]).components(separatedBy: "\\\\") {
                let text = stripMarkup(part)
                if !text.isEmpty { lines.append(text) }
            }
            searchStart = closing
        }
        return lines
    }

    static func firstArgument(of command: String, in source: String) -> String? {
        guard let range = source.range(of: "\\" + command + "{"),
              let closing = ResumeTemplate.matchingBrace(in: source, openingAfter: range.upperBound)
        else { return nil }
        return stripMarkup(String(source[range.upperBound..<closing]))
    }

    // MARK: - Sections

    static func sections(in source: String) -> [ResumeDocument.Section] {
        var sections: [ResumeDocument.Section] = []
        var searchStart = source.startIndex
        var slotCounter = 0

        while let open = source.range(of: "\\begin{rSection}{", range: searchStart..<source.endIndex) {
            guard let titleEnd = ResumeTemplate.matchingBrace(in: source, openingAfter: open.upperBound),
                  let close = source.range(of: "\\end{rSection}", range: titleEnd..<source.endIndex)
            else { break }

            let title = String(source[open.upperBound..<titleEnd])
            let body = String(source[source.index(after: titleEnd)..<close.lowerBound])
            sections.append(ResumeDocument.Section(
                title: title,
                blocks: blocks(in: body, slotCounter: &slotCounter)
            ))
            searchStart = close.upperBound
        }
        return sections
    }

    /// Splits a section body into blocks. Order is preserved exactly, since that order is what
    /// a machine reading the PDF will see.
    static func blocks(in body: String, slotCounter: inout Int) -> [ResumeDocument.Block] {
        var blocks: [ResumeDocument.Block] = []

        // A two-column skills table becomes one labelled line per row. This is the fix for the
        // measured extraction fault, not a cosmetic choice: as a table the labels detach from
        // their values in the text stream.
        for row in tabularRows(in: body) {
            blocks.append(.labelled(label: row.label, value: row.value))
        }

        var pendingHeading: String?
        var pendingHeadingLinks: [ResumeDocument.Link] = []
        var pendingSubheading: String?
        var pendingDates: String?
        var bullets: [ResumeDocument.Bullet] = []

        func flushEntry() {
            guard let heading = pendingHeading else {
                // Bullets with no heading of their own still belong somewhere.
                if !bullets.isEmpty {
                    blocks.append(.entry(ResumeDocument.Entry(heading: "", bullets: bullets)))
                    bullets = []
                }
                return
            }
            blocks.append(.entry(ResumeDocument.Entry(
                heading: heading, headingLinks: pendingHeadingLinks,
                subheading: pendingSubheading, dates: pendingDates, bullets: bullets
            )))
            pendingHeading = nil
            pendingHeadingLinks = []
            pendingSubheading = nil
            pendingDates = nil
            bullets = []
        }

        for rawLine in stripTabulars(body).components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("%") { continue }
            if line.hasPrefix("\\begin{itemize}") || line.hasPrefix("\\end{itemize}") { continue }
            if line.hasPrefix("\\itemsep") || line.hasPrefix("\\vspace") || line.hasPrefix("\\newpage") { continue }

            if line.hasPrefix("\\item") {
                let raw = String(line.dropFirst("\\item".count))
                let text = stripMarkup(raw)
                if !text.isEmpty {
                    bullets.append(ResumeDocument.Bullet(
                        slotID: "item-\(slotCounter)", text: text, links: links(in: raw)))
                    slotCounter += 1
                }
                continue
            }

            // A heading line: bold or \textbf, often with a \hfill date.
            if line.contains("{\\bf") || line.contains("\\textbf{") {
                flushEntry()
                let (left, right) = splitAtHfill(line)
                let heading = stripMarkup(left)
                if !heading.isEmpty {
                    pendingHeading = heading
                    pendingHeadingLinks = links(in: left)
                    pendingDates = right.map(stripMarkup).flatMap { $0.isEmpty ? nil : $0 }
                }
                continue
            }

            // Anything else is prose: a summary paragraph, or a continuation under a heading.
            let text = stripMarkup(line)
            guard !text.isEmpty else { continue }
            if pendingHeading != nil, bullets.isEmpty, pendingSubheading == nil {
                pendingSubheading = text
            } else if pendingHeading == nil {
                blocks.append(.paragraph(text))
            } else {
                bullets.append(ResumeDocument.Bullet(slotID: "item-\(slotCounter)", text: text))
                slotCounter += 1
            }
        }
        flushEntry()
        return blocks
    }

    static func splitAtHfill(_ line: String) -> (String, String?) {
        guard let range = line.range(of: "\\hfill") else { return (line, nil) }
        return (String(line[line.startIndex..<range.lowerBound]), String(line[range.upperBound...]))
    }

    // MARK: - Tables

    struct TabularRow { let label: String; let value: String }

    /// Reads `label & value \\` rows out of a tabular. Only these two-column skill tables are
    /// handled, which is the shape that breaks extraction.
    static func tabularRows(in body: String) -> [TabularRow] {
        var rows: [TabularRow] = []
        var searchStart = body.startIndex
        while let open = body.range(of: "\\begin{tabular}", range: searchStart..<body.endIndex),
              let close = body.range(of: "\\end{tabular}", range: open.upperBound..<body.endIndex) {
            var content = String(body[open.upperBound..<close.lowerBound])
            // Drop the column specification. Brace matching, not the first "}": a spec like
            // {@{}p{0.2\linewidth} p{0.78\linewidth}} closes several braces before its own,
            // and cutting at the first one leaves "p0.20 p0.78" glued to the first label.
            if content.first == "{", let specEnd = ResumeTemplate.matchingBrace(
                in: content, openingAfter: content.index(after: content.startIndex)
            ) {
                content = String(content[content.index(after: specEnd)...])
            }
            for raw in content.components(separatedBy: "\\\\") {
                // A row separator can carry an optional spacing argument, "\\[2pt]", which
                // otherwise arrives as the first characters of the next label.
                var row = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if row.hasPrefix("["), let end = row.firstIndex(of: "]") {
                    row = String(row[row.index(after: end)...])
                }
                let parts = splitOnUnescapedAmpersand(row)
                guard parts.count >= 2 else { continue }
                let label = stripMarkup(parts[0])
                let value = stripMarkup(parts.dropFirst().joined(separator: " & "))
                if !label.isEmpty, !value.isEmpty { rows.append(TabularRow(label: label, value: value)) }
            }
            searchStart = close.upperBound
        }
        return rows
    }

    /// Splits a table row on its column separator only. An escaped "\&" is an ampersand in the
    /// text, and treating it as a separator cut "ML \& Deep Learning" in half and left the
    /// label reading "ML".
    static func splitOnUnescapedAmpersand(_ row: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previous: Character?
        for character in row {
            if character == "&", previous != "\\" {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
            previous = character
        }
        parts.append(current)
        return parts
    }

    static func stripTabulars(_ body: String) -> String {
        var out = body
        while let open = out.range(of: "\\begin{tabular}"),
              let close = out.range(of: "\\end{tabular}", range: open.upperBound..<out.endIndex) {
            out.replaceSubrange(open.lowerBound..<close.upperBound, with: "")
        }
        // Layout wrappers hold no text of their own; left in, their names arrive as paragraphs.
        for wrapper in ["minipage", "center", "flushleft"] {
            out = out.replacingOccurrences(of: "\\begin{\(wrapper)}", with: "")
            out = out.replacingOccurrences(of: "\\end{\(wrapper)}", with: "")
        }
        return out
    }

    // MARK: - Markup

    /// Pulls out every `\href{url}{label}` before the markup is flattened, so a link survives
    /// as something clickable rather than as bare text.
    static func links(in text: String) -> [ResumeDocument.Link] {
        var found: [ResumeDocument.Link] = []
        var searchStart = text.startIndex
        while let range = text.range(of: "\\href{", range: searchStart..<text.endIndex) {
            guard let urlEnd = ResumeTemplate.matchingBrace(in: text, openingAfter: range.upperBound),
                  text.index(after: urlEnd) < text.endIndex,
                  text[text.index(after: urlEnd)] == "{",
                  let labelEnd = ResumeTemplate.matchingBrace(
                      in: text, openingAfter: text.index(urlEnd, offsetBy: 2))
            else { break }
            let url = String(text[range.upperBound..<urlEnd])
            let label = stripMarkup(String(text[text.index(urlEnd, offsetBy: 2)..<labelEnd]))
            if !label.isEmpty {
                // mailto: is for the contact block, not a body link.
                found.append(.init(label: label, url: url.replacingOccurrences(of: "mailto:", with: "")))
            }
            searchStart = labelEnd
        }
        return found
    }

    /// Reduces LaTeX to the words it prints.
    ///
    /// Commands that wrap text keep their content (`\textbf{Python}` becomes "Python"); commands
    /// that only affect layout are dropped. `\href{url}{label}` keeps the label, since a URL in
    /// the middle of a sentence is noise to a reader and to a parser.
    public static func stripMarkup(_ text: String) -> String {
        var out = text

        // \href{url}{label} -> label
        while let range = out.range(of: "\\href{") {
            guard let urlEnd = ResumeTemplate.matchingBrace(in: out, openingAfter: range.upperBound),
                  out.index(after: urlEnd) < out.endIndex,
                  out[out.index(after: urlEnd)] == "{",
                  let labelEnd = ResumeTemplate.matchingBrace(in: out, openingAfter: out.index(urlEnd, offsetBy: 2))
            else { break }
            let label = String(out[out.index(urlEnd, offsetBy: 2)..<labelEnd])
            out.replaceSubrange(range.lowerBound...labelEnd, with: label)
        }

        for command in ["textbf", "textit", "bf", "it", "emph", "textsuperscript", "small", "underline"] {
            while let range = out.range(of: "\\" + command + "{") {
                guard let closing = ResumeTemplate.matchingBrace(in: out, openingAfter: range.upperBound) else { break }
                let inner = String(out[range.upperBound..<closing])
                out.replaceSubrange(range.lowerBound...closing, with: inner)
            }
            out = out.replacingOccurrences(of: "{\\" + command + " ", with: "{")
        }

        out = out.replacingOccurrences(of: "\\hfill", with: " ")
        out = out.replacingOccurrences(of: "\\\\", with: " ")
        out = out.replacingOccurrences(of: "~", with: " ")
        for escaped in ["\\&": "&", "\\%": "%", "\\$": "$", "\\_": "_", "\\#": "#"] {
            out = out.replacingOccurrences(of: escaped.key, with: escaped.value)
        }
        // Any command left over is layout, and its braces are not content.
        out = out.replacingOccurrences(of: #"\\[a-zA-Z]+"#, with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        out = out.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
