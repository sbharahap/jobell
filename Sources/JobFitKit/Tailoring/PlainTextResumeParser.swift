import Foundation

/// Recovers structure from a resume that has already lost it: a PDF, or plain text.
///
/// Worse input than LaTeX, unavoidably. A `.tex` file still says which words are a section
/// heading and which are a table cell; a PDF says only where ink sat on a page, and the
/// structure has to be guessed back from layout conventions. Anything the original document
/// scrambled on the way out stays scrambled, which is why `sourceWarnings` exists: the user
/// should be told what was lost rather than shown a tidy screen built on damaged input.
public struct PlainTextResumeParser: Sendable {
    public init() {}

    public struct Result: Sendable {
        public let document: ResumeDocument
        /// Things that look wrong in the source and that no parser can repair.
        public let warnings: [String]
    }

    public func parse(_ text: String) -> Result {
        let lines = Self.usableLines(text)
        guard !lines.isEmpty else {
            return Result(document: ResumeDocument(name: "", contactLines: [], sections: []), warnings: [
                "No text could be read from this file. If it is a scan, there is no text layer to work from.",
            ])
        }

        var name = lines[0]
        var contact: [String] = []
        var index = 1
        // Contact details sit between the name and the first section heading.
        while index < lines.count, Self.headingTitle(lines[index]) == nil {
            for part in lines[index].components(separatedBy: CharacterSet(charactersIn: "\u{22C4}\u{00B7}|")) {
                let piece = part.trimmingCharacters(in: .whitespaces)
                if !piece.isEmpty { contact.append(piece) }
            }
            index += 1
            if index > 4 { break }
        }
        if name.count > 60 { name = String(name.prefix(60)) }

        var sections: [ResumeDocument.Section] = []
        var warnings: [String] = []
        var currentTitle: String?
        var blocks: [ResumeDocument.Block] = []
        var pendingEntry: ResumeDocument.Entry?
        var slot = 0

        func flushEntry() {
            if let entry = pendingEntry { blocks.append(.entry(entry)); pendingEntry = nil }
        }
        func flushSection() {
            flushEntry()
            if let title = currentTitle, !blocks.isEmpty {
                sections.append(ResumeDocument.Section(title: title, blocks: blocks))
            }
            blocks = []
        }

        while index < lines.count {
            let line = lines[index]
            index += 1

            if let title = Self.headingTitle(line) {
                flushSection()
                currentTitle = title
                continue
            }

            if let (before, heading) = Self.trailingHeading(line) {
                warnings.append("\"\(heading)\" arrived stuck to the end of another line, which is what a multi-column layout looks like once a PDF is read back as text. The section was recovered, but everything above it in that line may be scrambled.")
                if !before.isEmpty { blocks.append(.paragraph(before)) }
                flushSection()
                currentTitle = heading
                continue
            }

            if let bullet = Self.bulletText(line) {
                if pendingEntry == nil {
                    pendingEntry = ResumeDocument.Entry(heading: "", bullets: [])
                }
                pendingEntry?.bullets.append(.init(slotID: "item-\(slot)", text: bullet))
                slot += 1
                continue
            }

            if let (heading, dates) = Self.headingWithDates(line) {
                flushEntry()
                pendingEntry = ResumeDocument.Entry(heading: heading, dates: dates, bullets: [])
                continue
            }

            if pendingEntry != nil {
                pendingEntry?.bullets.append(.init(slotID: "item-\(slot)", text: line))
                slot += 1
            } else {
                blocks.append(.paragraph(line))
            }
        }
        flushSection()

        if sections.isEmpty {
            warnings.append("No section headings were recognised, so the whole document is treated as one block.")
        }
        return Result(
            document: ResumeDocument(name: name, contactLines: contact, sections: sections),
            warnings: warnings
        )
    }

    // MARK: - Line shapes

    /// Rejoins sentences the PDF broke across lines, and drops page markers.
    static func usableLines(_ text: String) -> [String] {
        var out: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(DocumentIngestor.pageMarkerPrefix) { continue }
            if let previous = out.last, Self.isContinuation(of: previous, line: line) {
                out[out.count - 1] = previous + " " + line
            } else {
                out.append(line)
            }
        }
        return out
    }

    static func isContinuation(of previous: String, line: String) -> Bool {
        if bulletText(line) != nil || headingTitle(line) != nil { return false }
        if headingWithDates(line) != nil || trailingHeading(line) != nil { return false }
        if let last = previous.last, ".:!?".contains(last) { return false }
        guard let first = line.first else { return false }
        return first.isLowercase || first.isNumber || first == "&" || bulletText(previous) != nil
    }

    /// A section heading is a line that is entirely upper case.
    ///
    /// The whole line, not a prefix of it. "DEWA FX - Algorithmic Gold Trading System" opens
    /// with two capitalised words and is a project name, and treating any capitalised opening as
    /// a heading turns every such project into a new section.
    static func headingTitle(_ line: String) -> String? {
        let words = line.split(separator: " ").map(String.init)
        guard !words.isEmpty, words.count <= 5 else { return nil }
        for word in words {
            let letters = word.filter(\.isLetter)
            guard !letters.isEmpty, letters.allSatisfy(\.isUppercase),
                  !word.contains("."), !word.contains(",")
            else { return nil }
        }
        let title = words.joined(separator: " ")
        guard title.filter(\.isLetter).count >= 4 else { return nil }
        return title
    }

    /// A heading that ended up welded to the end of another line.
    ///
    /// This is what a collapsed multi-column layout looks like in extracted text, and it is the
    /// case that actually matters: in the first real resume, "WORK EXPERIENCE" arrived stuck to
    /// the end of a skills table row, so every job underneath it was filed under skills. Split
    /// here, and warned about, because the boundary is real even though the line is damaged.
    static func trailingHeading(_ line: String) -> (before: String, heading: String)? {
        let words = line.split(separator: " ").map(String.init)
        guard words.count > 2 else { return nil }
        var taken: [String] = []
        for word in words.reversed() {
            let letters = word.filter(\.isLetter)
            guard !letters.isEmpty, letters.allSatisfy(\.isUppercase),
                  !word.contains("."), !word.contains(",")
            else { break }
            taken.insert(word, at: 0)
        }
        // Two or more words, so a trailing acronym is not mistaken for a heading.
        guard taken.count >= 2, taken.count < words.count else { return nil }
        let heading = taken.joined(separator: " ")
        guard heading.filter(\.isLetter).count >= 6 else { return nil }
        return (words.dropLast(taken.count).joined(separator: " "), heading)
    }

    static func bulletText(_ line: String) -> String? {
        for marker in ["\u{2022}", "\u{00B7}", "-", "*"] where line.hasPrefix(marker) {
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// "Job title - Company  Apr 2026 - Dec 2026": a heading with a date range at the end.
    static func headingWithDates(_ line: String) -> (String, String?)? {
        let pattern = #"\s((?:[A-Z][a-z]{2}\s)?\d{4}\s*[-\u{2013}]\s*(?:(?:[A-Z][a-z]{2}\s)?\d{4}|Present|present))\s*$"#
        guard let match = line.range(of: pattern, options: .regularExpression) else { return nil }
        let heading = String(line[line.startIndex..<match.lowerBound]).trimmingCharacters(in: .whitespaces)
        let dates = String(line[match]).trimmingCharacters(in: .whitespaces)
        return heading.isEmpty ? nil : (heading, dates)
    }
}
