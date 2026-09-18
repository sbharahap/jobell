import Foundation

public enum ExportError: Error, LocalizedError {
    case reviewIncomplete(pending: Int)
    case engineMissing
    case compileFailed(log: String)
    case macOSOnly

    public var errorDescription: String? {
        switch self {
        case .reviewIncomplete(let pending):
            return "\(pending) suggestion\(pending == 1 ? "" : "s") still need your decision. Export unlocks once every one has been accepted, rejected or edited."
        case .engineMissing:
            return "No LaTeX engine was found. Install one with `brew install tectonic`, which needs no administrator password, then reopen the app."
        case .compileFailed(let log):
            // Brief 16.3: show the real error rather than emitting a broken PDF quietly.
            return "pdflatex could not build the document:\n\(log)"
        case .macOSOnly:
            return "PDF export runs pdflatex as a separate process, which iOS does not allow. Export from the Mac app."
        }
    }
}

/// Builds the tailored resume by substituting approved text into the user's own template, then
/// compiling it (brief 16.3).
///
/// Nothing here generates LaTeX. The model never sees the template, and the only change made to
/// the source is replacing the contents of slots that already existed.
public struct PDFExporter: Sendable {
    public init() {}

    /// Engines in preference order.
    ///
    /// tectonic first: it installs without an administrator password, is a single binary rather
    /// than a multi-gigabyte distribution, and fetches the packages a document needs on demand.
    /// pdflatex is what brief 16.3 names and is used when a full TeX install is already there.
    static let engines = ["tectonic", "pdflatex", "xelatex", "lualatex"]

    static let searchPaths = [
        "/opt/homebrew/bin", "/usr/local/bin",
        "/Library/TeX/texbin", "/usr/local/texlive/bin",
    ]

    /// Always nil on iOS, which cannot launch another process. Export there takes the native
    /// renderer, the route this app already falls back to on a Mac with no LaTeX installed.
    public static func locateEngine() -> URL? {
        #if !os(macOS)
        return nil
        #else
        let manager = FileManager.default
        for engine in engines {
            for directory in searchPaths {
                let path = URL(fileURLWithPath: directory).appendingPathComponent(engine)
                if manager.isExecutableFile(atPath: path.path) { return path }
            }
        }
        return nil
        #endif
    }

    /// tectonic takes a different command line from the TeX Live engines, so the arguments
    /// follow the engine rather than being written once and hoped for.
    static func arguments(for engine: URL, tex: URL, outputDirectory: URL) -> [String] {
        if engine.lastPathComponent == "tectonic" {
            return ["--outdir", outputDirectory.path, "--keep-logs", tex.path]
        }
        return [
            "-interaction=nonstopmode", "-halt-on-error",
            "-output-directory", outputDirectory.path, tex.path,
        ]
    }

    /// Substitutes final text into the template without touching anything around it.
    ///
    /// Replacements run back to front so that each one's range stays valid: editing from the
    /// front shifts every later index by the change in length.
    public func render(
        template: ResumeTemplate,
        suggestions: [Suggestion]
    ) -> String {
        var source = template.rawSource
        let slots = template.slots()
        let bySlot = Dictionary(
            suggestions.compactMap { suggestion -> (String, Suggestion)? in
                guard let slotID = suggestion.anchorRange.slotID else { return nil }
                return (slotID, suggestion)
            },
            uniquingKeysWith: { first, _ in first }
        )

        for slot in slots.reversed() {
            guard let suggestion = bySlot[slot.id] else { continue }
            source.replaceSubrange(slot.contentRange, with: Self.escapeForLaTeX(suggestion.finalText))
        }
        return source
    }

    /// Characters that mean something to LaTeX and must not, when they come from user text.
    /// Without this a stray "%" comments out the rest of a line and the document silently loses
    /// its ending.
    static func escapeForLaTeX(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "\\": out += "\\textbackslash{}"
            case "&", "%", "$", "#", "_", "{", "}": out += "\\" + String(character)
            case "~": out += "\\textasciitilde{}"
            case "^": out += "\\textasciicircum{}"
            // Typographic punctuation the resume fonts have no glyph for under T1. The engine
            // drops it with only a log line, so "project's" typed with a curly apostrophe came
            // out as "projects".
            case "\u{2019}": out += "'"
            case "\u{2018}": out += "`"
            case "\u{201C}": out += "``"
            case "\u{201D}": out += "''"
            case "\u{2013}": out += "--"
            case "\u{2014}": out += "---"
            case "\u{2026}": out += "\\ldots{}"
            default: out.append(character)
            }
        }
        return out
    }

    /// A resume class or style file sitting beside the template is part of the document, and
    /// LaTeX looks for it next to the file it is compiling. Without copying it the compile fails
    /// on line one with "File `resume.cls' not found", which is a confusing error for something
    /// the user did supply.
    static func copySupportFiles(of template: ResumeTemplate, into workingDirectory: URL) {
        guard let templateDirectory = template.sourceDirectory else { return }
        let siblings = (try? FileManager.default.contentsOfDirectory(
            at: templateDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in siblings where ["cls", "sty", "bst"].contains(file.pathExtension.lowercased()) {
            let target = workingDirectory.appendingPathComponent(file.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.copyItem(at: file, to: target)
            }
        }
    }

    public func export(
        template: ResumeTemplate,
        session: TailoringSession,
        to destination: URL
    ) throws -> URL {
        #if !os(macOS)
        throw ExportError.macOSOnly
        #else
        // Brief 16.2: locked while anything is unreviewed. Checked here as well as in the UI,
        // because this is the last point before a document exists.
        guard session.canExport else {
            throw ExportError.reviewIncomplete(pending: session.pendingCount)
        }
        guard let engine = Self.locateEngine() else { throw ExportError.engineMissing }

        // Compiled in a folder of its own, so only the PDF lands where the user chose. Compiling
        // beside the destination left the .tex and .log there, and the PDF was easy to miss
        // among them.
        let workingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jobell-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workingDirectory) }
        let name = "tailored"
        let texURL = workingDirectory.appendingPathComponent(name + ".tex")
        try render(template: template, suggestions: session.suggestions)
            .write(to: texURL, atomically: true, encoding: .utf8)

        Self.copySupportFiles(of: template, into: workingDirectory)

        let process = Process()
        process.executableURL = engine
        process.arguments = Self.arguments(
            for: engine, tex: texURL, outputDirectory: workingDirectory)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let pdfURL = workingDirectory.appendingPathComponent(name + ".pdf")
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: pdfURL.path) else {
            let log = String(data: output, encoding: .utf8) ?? ""
            // Only the error lines: a full pdflatex log is thousands of lines of noise.
            let relevant = log.split(separator: "\n")
                .filter { $0.hasPrefix("!") || $0.contains("Error") || $0.hasPrefix("l.") }
                .prefix(12).joined(separator: "\n")
            throw ExportError.compileFailed(log: relevant.isEmpty ? String(log.suffix(600)) : relevant)
        }
        // The save panel already asked before replacing a file of this name.
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: pdfURL, to: destination)
        return destination
        #endif
    }
}
