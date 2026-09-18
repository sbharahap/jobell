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
    /// Where the template file lives, so class and style files beside it can travel with it
    /// when the document is compiled somewhere else.
    public let sourceDirectory: URL?

    public init(id: String, format: Format = .latex, rawSource: String, sourceDirectory: URL? = nil) {
        self.id = id
        self.format = format
        self.rawSource = rawSource
        self.sourceDirectory = sourceDirectory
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

    /// Commands that wrap their content in braces. Everything else in the document is
    /// structure and is left alone.
    static let bracedCommands = ["resumeItem", "resumeSubItem", "cvitem"]

    /// Plain LaTeX `\item` takes no braces: its content runs to the end of the entry. Both
    /// forms have to be handled, because a template written either way is equally normal and
    /// supporting only the braced kind found zero slots in the first real resume tried.
    static let bareItemCommand = "\\item"

    /// Finds the replaceable slots by scanning for those commands and matching braces.
    ///
    /// Brace matching rather than a regular expression, because LaTeX content nests: an item
    /// containing `\textbf{Python}` has an inner pair, and a non-greedy regex stops at the first
    /// closing brace and silently truncates the line.
    public func slots() -> [Slot] {
        var found: [Slot] = []
        let source = rawSource

        for command in Self.bracedCommands {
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
        found.append(contentsOf: Self.bareItems(in: source, startingAt: found.count))
        return found.sorted { $0.contentRange.lowerBound < $1.contentRange.lowerBound }
    }

    /// Finds `\item ...` entries, whose content ends at the next `\item`, the end of the list,
    /// or a blank line. Trailing whitespace is left out of the range so a substitution does not
    /// swallow the line break and glue two entries together.
    static func bareItems(in source: String, startingAt index: Int) -> [Slot] {
        var found: [Slot] = []
        var searchStart = source.startIndex

        while let itemRange = source.range(of: bareItemCommand, options: .regularExpression,
                                           range: searchStart..<source.endIndex) {
            // `\itemsep` and `\items` start with the same letters; only a space or a brace
            // after `\item` means an actual entry.
            let after = itemRange.upperBound
            guard after < source.endIndex, source[after] == " " || source[after] == "\t" else {
                searchStart = itemRange.upperBound
                continue
            }

            var contentStart = after
            while contentStart < source.endIndex, source[contentStart] == " " || source[contentStart] == "\t" {
                contentStart = source.index(after: contentStart)
            }

            let terminators = ["\\item ", "\\end{itemize}", "\n\n"]
            var contentEnd = source.endIndex
            for terminator in terminators {
                if let stop = source.range(of: terminator, range: contentStart..<source.endIndex),
                   stop.lowerBound < contentEnd {
                    contentEnd = stop.lowerBound
                }
            }
            var trimmedEnd = contentEnd
            while trimmedEnd > contentStart,
                  let previous = Optional(source.index(before: trimmedEnd)),
                  source[previous] == " " || source[previous] == "\n" || source[previous] == "\t" {
                trimmedEnd = previous
            }

            if trimmedEnd > contentStart {
                found.append(Slot(
                    id: "item-\(index + found.count)",
                    command: "item",
                    contentRange: contentStart..<trimmedEnd,
                    text: String(source[contentStart..<trimmedEnd])
                ))
            }
            searchStart = contentEnd
        }
        return found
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
