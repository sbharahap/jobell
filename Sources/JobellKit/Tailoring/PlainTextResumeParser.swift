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

    /// Parses extracted text and re-attaches links read from the source PDF.
    ///
    /// The links arrive separately because they live in annotations rather than in the text, so
    /// they are matched back onto the lines whose words they cover.
    public func parse(_ text: String, links: [ResumeDocument.Link]) -> Result {
        var result = parse(text)
        guard !links.isEmpty else { return result }

        var remainingLinks = links
        var document = result.document
        for sectionIndex in document.sections.indices {
            for blockIndex in document.sections[sectionIndex].blocks.indices {
                guard case .entry(var entry) = document.sections[sectionIndex].blocks[blockIndex]
                else { continue }
                var entryLinks: [ResumeDocument.Link] = []
                for (linkIndex, link) in remainingLinks.enumerated() {
                    if entry.heading.contains(link.label) {
                        entryLinks.append(link)
                        remainingLinks.remove(at: linkIndex)
                        break
                    }
                }
                entry.headingLinks = entryLinks.isEmpty ? links.filter { entry.heading.contains($0.label) } : entryLinks
                for bulletIndex in entry.bullets.indices {
                    let bulletText = entry.bullets[bulletIndex].text
                    var bulletLinks: [ResumeDocument.Link] = []
                    for (linkIndex, link) in remainingLinks.enumerated() {
                        if bulletText.contains(link.label) {
                            bulletLinks.append(link)
                            remainingLinks.remove(at: linkIndex)
                            break
                        }
                    }
                    entry.bullets[bulletIndex].links = bulletLinks.isEmpty ? links.filter { bulletText.contains($0.label) } : bulletLinks
                }
                document.sections[sectionIndex].blocks[blockIndex] = .entry(entry)
            }
        }
        result = Result(document: document, warnings: result.warnings)
        return result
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
        /// A heading recovered from the end of another line, held until the section it names
        /// actually starts.
        var deferredHeading: String?
        var slot = 0

        /// Whether the next usable line is a bullet, which makes this line its heading.
        func nextIsBullet(after position: Int) -> Bool {
            guard position < lines.count else { return false }
            return Self.bulletText(lines[position]) != nil
        }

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
                deferredHeading = nil
                continue
            }

            if let (before, heading) = Self.trailingHeading(line) {
                // The text in front of a welded heading is the collapsed row itself, and there
                // is positive evidence it is damaged: that is where the heading came from. In
                // the real resume it read "Languages ML & Deep Learning LLM Engineering
                // Infrastructure", four labels run together with their values stranded on the
                // lines below. Printing it puts a line on the resume that means nothing.
                //
                // Dropped rather than kept, and only because the damage is proven rather than
                // suspected. The values it labelled are not touched: they still carry the
                // content, and the user is told what was lost and how to avoid losing it.
                if before.isEmpty {
                    warnings.append("\"\(heading)\" arrived stuck to the end of another line, which is what a multi-column layout looks like once a PDF is read back as text.")
                } else {
                    warnings.append("The line \"\(before)\" and the heading \"\(heading)\" were welded together in this file, which happens when a multi-column table is flattened. That line was the table's labels with their values stranded below, so it has been left out; the values themselves are kept. Exporting from a LaTeX or plain text source keeps the labels attached.")
                }
                // The switch is deferred, not made here.
                //
                // A collapsed column pulls the heading forward, ahead of content that still
                // belongs to the section above it. In the real resume the skills table's header
                // row carried "WORK EXPERIENCE" on its end while the skill values came after,
                // so switching immediately filed every skill under work experience. Holding the
                // switch until the new section's own content starts puts them back.
                deferredHeading = heading
                continue
            }

            // The new section really begins at its first entry or bullet.
            if let pending = deferredHeading, Self.headingWithDates(line) != nil
                || Self.bulletText(line) != nil || nextIsBullet(after: index) {
                flushSection()
                currentTitle = pending
                deferredHeading = nil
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

            // A project title carries no date, so it has to be recognised by position: a
            // non-bullet line sitting directly above bullets is their heading. Without this,
            // "AGARSCOPE - Automated Bacterial Colony Counting" was rendered as a bullet of
            // its own, alongside the points that describe it.
            if nextIsBullet(after: index) {
                flushEntry()
                pendingEntry = ResumeDocument.Entry(heading: line, bullets: [])
                continue
            }

            if pendingEntry != nil {
                pendingEntry?.bullets.append(.init(slotID: "item-\(slot)", text: line))
                slot += 1
            } else {
                blocks.append(.paragraph(line))
            }
        }
        // A deferred heading whose content never arrived still names a real section.
        if let pending = deferredHeading {
            flushSection()
            currentTitle = pending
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
        // Contact details stand on their own. An email begins lower case, so without this the
        // name line swallowed it: "DEWI KUSUMA dewi@example.com".
        if isContactDetail(line) || isContactDetail(previous) { return false }
        guard let last = previous.last, let first = line.first else { return false }
        // A sentence that closed is finished.
        if ".:!?".contains(last) { return false }
        // A line ending mid-clause continues whatever the next one starts with. Without this,
        // "...Metal Performance Shaders," / "Apple Neural Engine). Seeking..." became two
        // paragraphs, because the continuation happened to begin with a capital.
        if ",;-\u{2013}(".contains(last) { return true }
        return first.isLowercase || first.isNumber || first == "&" || first == ")"
            || bulletText(previous) != nil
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
    /// Section names that appear on their own, which a length rule cannot separate from an
    /// acronym: "EMPLOYMENT" and "API" are both single upper-case words at the end of a line.
    ///
    /// A list rather than a heuristic because the alternative fails both ways. Requiring two
    /// words missed "EMPLOYMENT" welded to a skills table, and every job in that resume was
    /// filed under skills with no warning at all. Accepting any single word would turn
    /// "...served through a Python API" into a section break.
    static let commonSectionNames: Set<String> = [
        "SUMMARY", "PROFILE", "OBJECTIVE", "ABOUT",
        "EXPERIENCE", "EMPLOYMENT", "WORK", "CAREER", "HISTORY",
        "EDUCATION", "QUALIFICATIONS", "TRAINING",
        "SKILLS", "EXPERTISE", "COMPETENCIES", "TECHNOLOGIES", "STACK",
        "PROJECTS", "PORTFOLIO", "PUBLICATIONS", "RESEARCH",
        "CERTIFICATIONS", "CERTIFICATES", "LICENSES", "AWARDS", "ACHIEVEMENTS",
        "LANGUAGES", "INTERESTS", "VOLUNTEERING", "REFERENCES", "CONTACT",
    ]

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
        guard !taken.isEmpty, taken.count < words.count else { return nil }
        let heading = taken.joined(separator: " ")

        if taken.count == 1 {
            // One word is only a heading if it is a name sections are actually given.
            guard commonSectionNames.contains(heading) else { return nil }
        } else {
            guard heading.filter(\.isLetter).count >= 6 else { return nil }
        }
        return (words.dropLast(taken.count).joined(separator: " "), heading)
    }

    static func isContactDetail(_ line: String) -> Bool {
        if line.contains("@") { return true }
        if line.hasPrefix("+"), line.dropFirst().prefix(3).allSatisfy(\.isNumber) { return true }
        for host in ["linkedin.com", "github.com", "http://", "https://", "www."]
        where line.lowercased().contains(host) { return true }
        return false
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
