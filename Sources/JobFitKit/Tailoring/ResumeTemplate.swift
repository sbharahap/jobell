import Foundation

/// The user's own LaTeX resume, used as a mould rather than rewritten (brief 16.3).
///
/// Approach B from the brief: the system replaces the text inside slots that already exist and
/// touches no syntax around them. The reason is measured elsewhere in this project - a ~3B model
/// asked to produce structured output drops and mangles it - and LaTeX punishes that harder than
/// most formats, where one missing brace fails the whole document.
public struct ResumeTemplate: Codable, Sendable {
    public enum Format: String, Codable, Sendable {
        case latex
    }

    public let id: String
    public let format: Format
    /// The file exactly as the user wrote it. Never mutated; export writes a copy.
    public let rawSource: String

    public init(id: String, format: Format = .latex, rawSource: String) {
        self.id = id
        self.format = format
        self.rawSource = rawSource
    }

    /// One replaceable piece of text, and where its content sits in the source.
    public struct Slot: Sendable, Equatable {
        public let id: String
        /// The command that holds it, e.g. `resumeItem`.
        public let command: String
        /// Byte range of the content only, never including the braces or the command.
        public let contentRange: Range<String.Index>
        public let text: String
    }

    /// Commands whose contents are prose the user might want tailored. Everything else in the
    /// document is structure and is left alone.
    static let editableCommands = ["resumeItem", "item", "resumeSubItem", "cvitem"]

    /// Finds the replaceable slots by scanning for those commands and matching braces.
    ///
    /// Brace matching rather than a regular expression, because LaTeX content nests: an item
    /// containing `\textbf{Python}` has an inner pair, and a non-greedy regex stops at the first
    /// closing brace and silently truncates the line.
    public func slots() -> [Slot] {
        var found: [Slot] = []
        let source = rawSource

        for command in Self.editableCommands {
            let needle = "\\" + command + "{"
            var searchStart = source.startIndex
            while let commandRange = source.range(of: needle, range: searchStart..<source.endIndex) {
                guard let closing = Self.matchingBrace(in: source, openingAfter: commandRange.upperBound) else {
                    searchStart = commandRange.upperBound
                    continue
                }
                let contentRange = commandRange.upperBound..<closing
                found.append(Slot(
                    id: "\(command)-\(found.count)",
                    command: command,
                    contentRange: contentRange,
                    text: String(source[contentRange])
                ))
                searchStart = closing
            }
        }
        return found.sorted { $0.contentRange.lowerBound < $1.contentRange.lowerBound }
    }

    /// Walks forward counting depth, so the returned index is the brace that closes the one
    /// just opened, not the first one encountered. Escaped braces do not count.
    static func matchingBrace(in source: String, openingAfter start: String.Index) -> String.Index? {
        var depth = 1
        var index = start
        while index < source.endIndex {
            let character = source[index]
            let escaped = index > source.startIndex && source[source.index(before: index)] == "\\"
            if !escaped {
                if character == "{" { depth += 1 }
                if character == "}" {
                    depth -= 1
                    if depth == 0 { return index }
                }
            }
            index = source.index(after: index)
        }
        return nil
    }
}
