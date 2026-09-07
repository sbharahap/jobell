import Foundation

/// Cuts a document at meaning boundaries rather than at a fixed character count (brief 10).
///
/// The evidence this system needs looks like "project X used technology Y". Cutting every N
/// characters splits exactly that sentence in half and leaves both halves useless, so the
/// chunker works from the shape the document already has: section headings, then entries inside
/// a section, then bullets inside an entry.
public struct SemanticChunker: Sendable {
    /// NLContextualEmbedding truncates at 256 tokens, and anything past that is silently
    /// dropped. The tail of an entry is where the technology names usually are, so chunks are
    /// kept under a word budget that leaves room: BERT-style tokenisers run above one token per
    /// word on technical text.
    public static let maxWords = 170
    /// Below this a chunk carries no usable evidence on its own and is merged with its neighbour.
    public static let minWords = 12

    public struct Piece: Sendable, Equatable {
        public let text: String
        /// Nearest named heading, carried across page breaks. Shown to the user as provenance,
        /// so it has to name something: "PAGE 14" tells a reader nothing about what they are
        /// looking at, while "OPTENSE" tells them which project the evidence came from.
        public let sectionLabel: String
        /// Page it came from, kept alongside the label rather than instead of it, so evidence
        /// can be cited as "Coding Portfolio, page 6, OPTENSE" and found again by hand.
        public let pageNumber: Int?
        public let order: Int
    }

    public init() {}

    public func chunk(_ text: String, documentKind: DocumentKind) -> [Piece] {
        let sections = Self.splitIntoSections(Self.unwrapLines(text))
        var pieces: [Piece] = []
        for section in sections {
            for entry in Self.splitIntoEntries(section.body) {
                for part in Self.enforceWordBudget(entry) {
                    pieces.append(Piece(
                        text: part,
                        sectionLabel: section.label,
                        pageNumber: section.pageNumber,
                        order: pieces.count
                    ))
                }
            }
        }
        return Self.mergeStrays(pieces)
    }

    /// Rejoins sentences that the PDF text layer broke across lines.
    ///
    /// A PDF has no concept of a paragraph: it emits one line per rendered line, so a bullet
    /// wraps into several. Left alone, the continuation "detection architectures (FastSAM-s,
    /// CSRNet, ...)" looks exactly like a new entry title, and the chunker cut a project in half
    /// and left the second half with no project name on it. Evidence that does not say which
    /// project it belongs to is not evidence.
    static func unwrapLines(_ text: String) -> String {
        var out: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { out.append(""); continue }
            if let previous = out.last, isContinuation(of: previous, line: line) {
                out[out.count - 1] = previous + " " + line
            } else {
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    static func isContinuation(of previous: String, line: String) -> Bool {
        guard !previous.isEmpty else { return false }
        // A new bullet, a page marker or a heading always starts a new line of its own.
        if line.hasPrefix("•") || line.hasPrefix("·") || isPageMarker(line) { return false }
        if headingLabel(line) != nil { return false }
        if isPageMarker(previous) { return false }
        // A line ending on a word that cannot close a sentence is mid-sentence, whatever the
        // next line starts with. Without this, "...Supervisors in" / "Monitoring the Use of..."
        // reads as a new title and one sentence becomes two chunks.
        if endsOnDanglingWord(previous) { return true }
        // A previous line that closed its sentence is finished.
        if let last = previous.last, ".:!?".contains(last) { return false }
        // A line opening with a lowercase letter or a connective cannot be a title.
        guard let first = line.first else { return false }
        return first.isLowercase || first.isNumber || first == "(" || previous.hasPrefix("•")
    }

    /// Closed-class words that never end an English sentence.
    static let danglingWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "of", "in", "on", "at", "to", "for",
        "with", "from", "by", "as", "into", "onto", "over", "under", "per", "via",
        "that", "which", "who", "whose", "while", "when", "where", "than", "then",
        "using", "including", "between", "across", "through", "against", "about",
        "is", "are", "was", "were", "be", "been", "its", "their", "our", "his", "her",
    ]

    static func endsOnDanglingWord(_ line: String) -> Bool {
        guard let last = line.split(separator: " ").last else { return false }
        let word = last.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return danglingWords.contains(word)
    }

    // MARK: - Sections

    struct Section {
        let label: String
        let body: String
        let pageNumber: Int?
    }

    /// A heading is a short line that stands alone: all caps like "TECHNICAL SKILLS", or a page
    /// marker from the PDF extractor. Both resume and portfolio layouts use one or the other.
    static func splitIntoSections(_ text: String) -> [Section] {
        var sections: [Section] = []
        var label = "Document"
        var page: Int?
        var body: [String] = []

        func flush() {
            let joined = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { sections.append(Section(label: label, body: joined, pageNumber: page)) }
            body = []
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let number = Self.pageNumber(line) {
                // A page break is a boundary, not a new subject. The label carries over, because
                // a portfolio runs one project across several pages.
                flush()
                page = number
            } else if let heading = Self.headingLabel(line) {
                flush()
                label = heading
            } else {
                body.append(rawLine)
            }
        }
        flush()
        return sections
    }

    static func headingLabel(_ line: String) -> String? {
        // Page markers are handled as boundaries by the caller, never as headings.
        if isPageMarker(line) { return nil }
        guard !line.isEmpty, line.count <= 60 else { return nil }
        guard !line.hasPrefix("•"), !line.hasPrefix("-") else { return nil }

        let letters = line.filter(\.isLetter)
        guard letters.count >= 3 else { return nil }
        // All caps and no sentence punctuation: "PROJECTS", "TECHNICAL SKILLS", "OPTENSE".
        guard letters.allSatisfy(\.isUppercase) else { return nil }
        guard !line.contains("."), !line.contains(",") else { return nil }
        return line
    }

    // MARK: - Entries

    /// Inside a section, one entry is a title line plus the bullets under it. That is the unit
    /// that answers "what did you build and with what", so it is the unit worth retrieving.
    static func splitIntoEntries(_ body: String) -> [String] {
        let lines = body.components(separatedBy: .newlines)
        var entries: [String] = []
        var current: [String] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if Self.isPageMarker(line) || (Self.isEntryTitle(line) && !current.isEmpty) {
                entries.append(current.joined(separator: "\n"))
                current = []
            }
            if !Self.isPageMarker(line) { current.append(line) }
        }
        if !current.isEmpty { entries.append(current.joined(separator: "\n")) }
        return entries.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func isPageMarker(_ line: String) -> Bool {
        line.hasPrefix(DocumentIngestor.pageMarkerPrefix)
    }

    static func pageNumber(_ line: String) -> Int? {
        guard isPageMarker(line) else { return nil }
        let digits = line.dropFirst(DocumentIngestor.pageMarkerPrefix.count)
            .trimmingCharacters(in: CharacterSet(charactersIn: " >"))
        return Int(digits)
    }

    /// A title line introduces an entry: it is not a bullet, and it is short enough to be a name
    /// rather than a sentence of prose.
    static func isEntryTitle(_ line: String) -> Bool {
        guard !line.hasPrefix("•"), !line.hasPrefix("-"), !line.hasPrefix("·") else { return false }
        let words = line.split(separator: " ").count
        return words <= 14 && !line.hasSuffix(".")
    }

    // MARK: - Budget

    /// Splits an over-long entry at bullet boundaries, keeping the title on every part so each
    /// piece still says which project it belongs to. A bullet that cites a technology is
    /// worthless as evidence if the reader cannot tell what it was built for.
    static func enforceWordBudget(_ entry: String) -> [String] {
        guard wordCount(entry) > maxWords else { return [entry] }

        let lines = entry.components(separatedBy: .newlines)
        let title = lines.first ?? ""
        var parts: [String] = []
        var current: [String] = [title]

        for line in lines.dropFirst() {
            let candidate = (current + [line]).joined(separator: "\n")
            if wordCount(candidate) > maxWords, current.count > 1 {
                parts.append(current.joined(separator: "\n"))
                current = [title, line]
            } else {
                current.append(line)
            }
        }
        if current.count > 1 || parts.isEmpty { parts.append(current.joined(separator: "\n")) }
        return parts
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " || $0.isNewline }).count
    }

    /// A fragment too small to stand alone is folded into the piece before it rather than being
    /// indexed as its own chunk, where it would only add noise to the ranking.
    static func mergeStrays(_ pieces: [Piece]) -> [Piece] {
        var out: [Piece] = []
        for piece in pieces {
            if wordCount(piece.text) < minWords, let last = out.last,
               last.sectionLabel == piece.sectionLabel,
               wordCount(last.text) + wordCount(piece.text) <= maxWords {
                out[out.count - 1] = Piece(
                    text: last.text + "\n" + piece.text,
                    sectionLabel: last.sectionLabel,
                    pageNumber: last.pageNumber,
                    order: last.order
                )
            } else {
                out.append(Piece(
                    text: piece.text,
                    sectionLabel: piece.sectionLabel,
                    pageNumber: piece.pageNumber,
                    order: out.count
                ))
            }
        }
        return out
    }
}
