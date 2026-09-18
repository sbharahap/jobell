import Foundation

/// A resume as structure rather than as markup, so it can be rendered to a PDF whose reading
/// order a machine can follow (brief 16.3).
///
/// Applicant tracking systems read a PDF as a stream of text. Anything that makes the visual
/// order differ from the text order is where they fail, and the measured example is this user's
/// own skills table: a two-column `tabular` extracts as "Languages ML & Deep Learning LLM
/// Engineering Infrastructure" with the values detached below. Modelling the resume as a linear
/// sequence removes the possibility rather than mitigating it.
public struct ResumeDocument: Codable, Sendable {
    public var name: String
    /// Phone, location, email, links. One line each, kept short.
    public var contactLines: [String]
    public var sections: [Section]

    public init(name: String, contactLines: [String], sections: [Section]) {
        self.name = name
        self.contactLines = contactLines
        self.sections = sections
    }

    public struct Section: Codable, Sendable {
        public var title: String
        public var blocks: [Block]

        public init(title: String, blocks: [Block]) {
            self.title = title
            self.blocks = blocks
        }
    }

    /// Deliberately few shapes. Every one of them renders as a single column of text in the
    /// order it appears, which is the whole point.
    public enum Block: Codable, Sendable {
        /// Free prose, such as a summary.
        case paragraph(String)
        /// A labelled list line: "Languages: Python, Swift". Replaces the two-column table,
        /// keeping the label attached to its values in the text stream.
        case labelled(label: String, value: String)
        /// A job, project or degree: a heading, an optional right-hand date, and its bullets.
        case entry(Entry)
    }

    public struct Entry: Codable, Sendable {
        public var heading: String
        public var headingLinks: [Link] = []
        /// Employer, institution, or a parenthetical note.
        public var subheading: String?
        /// Rendered right-aligned on the heading line, and emitted after the heading in the
        /// text stream so the reading order stays linear.
        public var dates: String?
        public var bullets: [Bullet]

        public init(
            heading: String,
            headingLinks: [Link] = [],
            subheading: String? = nil,
            dates: String? = nil,
            bullets: [Bullet]
        ) {
            self.heading = heading
            self.headingLinks = headingLinks
            self.subheading = subheading
            self.dates = dates
            self.bullets = bullets
        }
    }

    /// A clickable label inside a line: "(More Info)", "(Certificate)".
    ///
    /// Carried through as data rather than flattened into the text, because a link that is only
    /// underlined blue is decoration. A reviewer who wants to see the project has to be able to
    /// click it, and an applicant tracking system reads the label either way.
    public struct Link: Codable, Sendable, Equatable {
        public var label: String
        public var url: String

        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    /// A bullet carries the id of the template slot it came from, so an approved suggestion can
    /// be substituted into exactly this line and nowhere else.
    public struct Bullet: Codable, Sendable {
        public var slotID: String
        public var text: String
        public var links: [Link]

        public init(slotID: String, text: String, links: [Link] = []) {
            self.slotID = slotID
            self.text = text
            self.links = links
        }
    }

    /// Applies reviewed suggestions by slot. A suggestion with no slot is ignored rather than
    /// guessed at: writing an approved line into the wrong bullet is worse than not writing it.
    public func applying(_ suggestions: [Suggestion]) -> ResumeDocument {
        let bySlot = Dictionary(
            suggestions.compactMap { suggestion -> (String, String)? in
                guard let slotID = suggestion.anchorRange.slotID else { return nil }
                return (slotID, suggestion.finalText)
            },
            uniquingKeysWith: { first, _ in first }
        )
        guard !bySlot.isEmpty else { return self }

        var copy = self
        for sectionIndex in copy.sections.indices {
            for blockIndex in copy.sections[sectionIndex].blocks.indices {
                guard case .entry(var entry) = copy.sections[sectionIndex].blocks[blockIndex] else { continue }
                for bulletIndex in entry.bullets.indices {
                    if let replacement = bySlot[entry.bullets[bulletIndex].slotID] {
                        entry.bullets[bulletIndex].text = replacement
                    }
                }
                copy.sections[sectionIndex].blocks[blockIndex] = .entry(entry)
            }
        }
        return copy
    }

    /// Every bullet, in document order, as the lines tailoring can rewrite.
    public var tailorableLines: [ResumeLine] {
        var lines: [ResumeLine] = []
        var offset = 0
        for section in sections {
            for block in section.blocks {
                guard case .entry(let entry) = block else { continue }
                for bullet in entry.bullets {
                    lines.append(ResumeLine(
                        text: bullet.text,
                        anchorRange: AnchorRange(location: offset, length: bullet.text.count, slotID: bullet.slotID)
                    ))
                    offset += bullet.text.count + 1
                }
            }
        }
        return lines
    }
}
