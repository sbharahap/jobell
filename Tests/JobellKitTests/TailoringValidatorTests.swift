import SwiftData
import CoreText
import Foundation
import Testing
@testable import JobellKit

/// Written before the tailoring prompt, as brief 10 requires, and stricter than the skill
/// validator because the output is different in kind.
///
/// A wrong skill classification shows the user a wrong label on a screen. A wrong resume line
/// goes into a document they send to an employer and then have to defend in an interview. So a
/// suggestion carrying an unsupported claim is rejected outright rather than weakened: brief
/// 7.2 makes the hallucination rate zero, and there is no softer version of zero.
@Suite("Tailoring validator")
struct TailoringValidatorTests {
    let evidence: [String: String] = [
        "resume#1": "AGARSCOPE - Automated Bacterial Colony Counting. Built a U2-Net segmentation "
            + "stage for Petri dish detection (99.5% Dice, 99.1% IoU), then benchmarked five "
            + "detection architectures for colony counting, reaching 4.63 mean absolute error.",
        "resume#2": "VIREEL. MLX Whisper speech-to-text feeding a 4-bit quantized "
            + "Llama-3.2-3B-Instruct summarizer. Reached 88.7% transcription accuracy.",
        "portfolio#5": "OPTENSE. Finally, we utilize Rust and Apple Push Notification services "
            + "to deliver violation data in real time to the iOS application.",
    ]

    func validate(original: String, proposed: String, cites: [String]) -> Suggestion {
        TailoringValidator(evidenceChunks: evidence).validate(
            Suggestion(
                id: "s1",
                anchorRange: AnchorRange(location: 0, length: original.count),
                originalText: original,
                proposedText: proposed,
                reason: "tailored to the posting",
                evidenceIds: cites
            )
        )
    }

    // MARK: - Rewording is allowed

    /// The whole point of tailoring: the same facts, worded for this posting. Nothing new is
    /// claimed here, so nothing should be blocked.
    @Test("rewording the same facts survives")
    func rewordingSurvives() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection",
            proposed: "Designed and shipped a U2-Net segmentation stage for Petri dish detection",
            cites: ["resume#1"]
        )
        #expect(out.status == .pending)
        #expect(out.rejectionReason == nil)
    }

    @Test("dropping detail is allowed")
    func shorteningSurvives() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection (99.5% Dice)",
            proposed: "Built a U2-Net segmentation stage for Petri dish detection",
            cites: ["resume#1"]
        )
        #expect(out.rejectionReason == nil)
    }

    // MARK: - Invented technologies

    /// The failure this exists for. The posting wants Kubernetes, the documents have never
    /// heard of it, and a helpful model adds it.
    @Test("a technology that appears nowhere is rejected")
    func inventedTechnologyRejected() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection",
            proposed: "Built a U2-Net segmentation stage deployed on Kubernetes",
            cites: ["resume#1"]
        )
        #expect(out.status == .rejected)
        #expect(out.rejectionReason?.contains("Kubernetes") == true)
    }

    /// Real elsewhere in the knowledge base but not in what this line cites: still not evidence
    /// for this line.
    @Test("a technology from an uncited chunk is rejected")
    func technologyFromUncitedChunkRejected() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection",
            proposed: "Built a U2-Net segmentation stage using MLX Whisper",
            cites: ["resume#1"]
        )
        #expect(out.status == .rejected)
    }

    // MARK: - Invented numbers

    /// Brief 0.1 names numbers alongside skills. An invented metric is the most quotable thing
    /// on a resume and the easiest to be caught out on.
    @Test("a number that appears nowhere is rejected")
    func inventedNumberRejected() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection",
            proposed: "Built a U2-Net segmentation stage, cutting processing time by 40%",
            cites: ["resume#1"]
        )
        #expect(out.status == .rejected)
        #expect(out.rejectionReason?.contains("40") == true)
    }

    @Test("a number that is in the evidence survives")
    func supportedNumberSurvives() {
        let out = validate(
            original: "Built a U2-Net segmentation stage for Petri dish detection",
            proposed: "Built a U2-Net segmentation stage for Petri dish detection at 99.5% Dice",
            cites: ["resume#1"]
        )
        #expect(out.rejectionReason == nil)
    }

    // MARK: - Citations

    @Test("a suggestion citing nothing is rejected")
    func uncitedRejected() {
        let out = validate(
            original: "Built a U2-Net segmentation stage",
            proposed: "Architected a U2-Net segmentation pipeline",
            cites: []
        )
        #expect(out.status == .rejected)
    }

    @Test("a suggestion citing a chunk that does not exist is rejected")
    func inventedCitationRejected() {
        let out = validate(
            original: "Built a U2-Net segmentation stage",
            proposed: "Architected a U2-Net segmentation pipeline",
            cites: ["resume#99"]
        )
        #expect(out.status == .rejected)
    }

    // MARK: - Collective voice

    /// The portfolio says "we utilize Rust" and the Rust was a teammate's. No model recovers
    /// that from the text, so the suggestion is flagged for confirmation rather than trusted.
    @Test("evidence written in the collective voice is flagged, not silently trusted")
    func collectiveVoiceFlagged() {
        let out = validate(
            original: "Delivered violation data to the iOS application",
            proposed: "Delivered violation data to the iOS application using Rust",
            cites: ["portfolio#5"]
        )
        #expect(out.collectiveVoiceEvidence)
    }

    @Test("evidence written in the first person singular is not flagged")
    func singularVoiceNotFlagged() {
        let out = validate(
            original: "Built a U2-Net segmentation stage",
            proposed: "Built and benchmarked a U2-Net segmentation stage",
            cites: ["resume#1"]
        )
        #expect(!out.collectiveVoiceEvidence)
    }

    // MARK: - The user's own words are never blocked

    /// Brief 16.2 draws this line deliberately. The validator stops the AI inventing; it does
    /// not police what the user writes about themselves. The UI marks it instead.
    @Test("a manual edit is never rejected, however unsupported")
    func manualEditNeverBlocked() {
        var suggestion = Suggestion(
            id: "s1", anchorRange: AnchorRange(location: 0, length: 10),
            originalText: "Built a segmentation stage",
            proposedText: "Built a segmentation stage",
            reason: "", evidenceIds: ["resume#1"]
        )
        suggestion.apply(.editedManual, manualText: "Led a 30-person Kubernetes migration")
        let out = TailoringValidator(evidenceChunks: evidence).validate(suggestion)
        #expect(out.status == .editedManual)
        #expect(out.finalText == "Led a 30-person Kubernetes migration")
        #expect(out.rejectionReason == nil)
    }
}

@Suite("Resume template")
struct ResumeTemplateTests {
    let source = """
    \\documentclass{article}
    \\begin{document}
    \\section{Projects}
    \\resumeItem{Built a U2-Net segmentation stage for \\textbf{Petri dish} detection}
    \\resumeItem{Architected an end-to-end on-device pipeline}
    \\end{document}
    """

    /// Content nests: an item containing \\textbf{...} has an inner pair, and a non-greedy
    /// regular expression stops at the first closing brace and silently truncates the line.
    @Test("nested braces do not truncate a slot")
    func nestedBraces() {
        let slots = ResumeTemplate(id: "t", rawSource: source).slots()
        #expect(slots.count == 2)
        #expect(slots[0].text == "Built a U2-Net segmentation stage for \\textbf{Petri dish} detection")
        #expect(slots[1].text == "Architected an end-to-end on-device pipeline")
    }

    /// Brief 16.3: only the content changes. Everything else in the file is the user's and is
    /// left exactly as it was.
    @Test("substitution changes the content and nothing else")
    func substitutionLeavesStructureAlone() {
        let template = ResumeTemplate(id: "t", rawSource: source)
        let slots = template.slots()
        var suggestion = Suggestion(
            id: "s1",
            anchorRange: AnchorRange(location: 0, length: 10, slotID: slots[0].id),
            originalText: slots[0].text,
            proposedText: "Designed a U2-Net segmentation stage",
            reason: "", evidenceIds: ["c1"]
        )
        suggestion.apply(.accepted)

        let rendered = PDFExporter().render(template: template, suggestions: [suggestion])
        #expect(rendered.contains("\\documentclass{article}"))
        #expect(rendered.contains("\\section{Projects}"))
        #expect(rendered.contains("Designed a U2-Net segmentation stage"))
        #expect(rendered.contains("Architected an end-to-end on-device pipeline"))
        #expect(!rendered.contains("Built a U2-Net"))
    }

    /// A stray percent sign comments out the rest of a line, and the document quietly loses its
    /// ending. User text has to be escaped before it becomes LaTeX.
    @Test("characters that mean something to LaTeX are escaped")
    func escaping() {
        #expect(PDFExporter.escapeForLaTeX("Cut cost by 40% & shipped") == "Cut cost by 40\\% \\& shipped")
        #expect(PDFExporter.escapeForLaTeX("C_index") == "C\\_index")
    }

    /// Under T1 fonts the engine drops a curly apostrophe with only a log line, so the exported
    /// resume said "projects" where the preview said "project's".
    @Test("typographic punctuation becomes its LaTeX spelling")
    func typographicPunctuation() {
        #expect(PDFExporter.escapeForLaTeX("project\u{2019}s") == "project's")
        #expect(PDFExporter.escapeForLaTeX("2024 \u{2013} 2025") == "2024 -- 2025")
    }

    /// Editing front to back invalidates every later range. Back to front keeps them valid.
    @Test("multiple substitutions do not shift each other")
    func multipleSubstitutions() {
        let template = ResumeTemplate(id: "t", rawSource: source)
        let slots = template.slots()
        let suggestions = slots.enumerated().map { index, slot -> Suggestion in
            var suggestion = Suggestion(
                id: "s\(index)",
                anchorRange: AnchorRange(location: 0, length: 1, slotID: slot.id),
                originalText: slot.text,
                proposedText: "REPLACED-\(index) with a much longer line than the original had",
                reason: "", evidenceIds: ["c1"]
            )
            suggestion.apply(.accepted)
            return suggestion
        }
        let rendered = PDFExporter().render(template: template, suggestions: suggestions)
        #expect(rendered.contains("REPLACED-0"))
        #expect(rendered.contains("REPLACED-1"))
        #expect(rendered.contains("\\end{document}"))
    }
}

@Suite("Export gating")
struct ExportGatingTests {
    func suggestion(_ id: String, _ status: SuggestionStatus) -> Suggestion {
        var s = Suggestion(id: id, anchorRange: AnchorRange(location: 0, length: 1),
                           originalText: "a", proposedText: "b", reason: "", evidenceIds: ["c1"])
        s.apply(status)
        return s
    }

    /// Brief 16.2 and 16.3. The lock exists so nobody exports a document containing a rewrite
    /// they never looked at.
    @Test("export stays locked while anything is pending")
    func lockedWhilePending() {
        let session = TailoringSession(suggestions: [
            suggestion("1", .accepted), suggestion("2", .pending),
        ])
        #expect(!session.canExport)
        #expect(session.pendingCount == 1)
    }

    @Test("every kind of decision counts as reviewed")
    func allDecisionsUnlock() {
        let session = TailoringSession(suggestions: [
            suggestion("1", .accepted), suggestion("2", .rejected), suggestion("3", .editedManual),
        ])
        #expect(session.canExport)
    }

    @Test("a rejected suggestion exports the original line, never the proposal")
    func rejectedKeepsOriginal() {
        var s = Suggestion(id: "1", anchorRange: AnchorRange(location: 0, length: 1),
                           originalText: "the original", proposedText: "the proposal",
                           reason: "", evidenceIds: ["c1"])
        s.apply(.rejected)
        #expect(s.finalText == "the original")
    }
}

@Suite("Bare item templates")
struct BareItemTemplateTests {
    /// The style the first real resume used. Supporting only `\resumeItem{...}` found zero
    /// slots in it, which would have made export silently do nothing.
    let source = """
    \\begin{rSection}{PROJECTS}
    \\textbf{AGARSCOPE}
     \\begin{itemize}
        \\itemsep -3pt {}
        \\item Collaborated with a PhD microbiologist to validate a colony-counting pipeline.
        \\item Built a U\\textsuperscript{2}-Net segmentation stage (99.5\\% Dice).
     \\end{itemize}
    \\end{rSection}
    """

    @Test("items without braces are found")
    func bareItemsFound() {
        let slots = ResumeTemplate(id: "t", rawSource: source).slots()
        #expect(slots.count == 2)
        #expect(slots[0].text == "Collaborated with a PhD microbiologist to validate a colony-counting pipeline.")
        #expect(slots[1].text.hasPrefix("Built a U\\textsuperscript{2}-Net"))
    }

    /// `\itemsep` begins with the same letters as `\item` and is spacing, not content.
    @Test("itemsep is not mistaken for an entry")
    func itemsepIgnored() {
        let slots = ResumeTemplate(id: "t", rawSource: source).slots()
        #expect(!slots.contains { $0.text.contains("-3pt") })
    }

    /// The range must stop before the newline, or a substitution swallows the break and glues
    /// the next entry onto the end of this one.
    @Test("substitution keeps the entries separate")
    func substitutionKeepsStructure() {
        let template = ResumeTemplate(id: "t", rawSource: source)
        let slots = template.slots()
        var suggestion = Suggestion(
            id: "s1", anchorRange: AnchorRange(location: 0, length: 1, slotID: slots[0].id),
            originalText: slots[0].text, proposedText: "Validated a colony-counting pipeline with a microbiologist.",
            reason: "", evidenceIds: ["c1"]
        )
        suggestion.apply(.accepted)
        let rendered = PDFExporter().render(template: template, suggestions: [suggestion])
        #expect(rendered.contains("\\item Validated a colony-counting pipeline"))
        #expect(rendered.contains("\\item Built a U\\textsuperscript{2}-Net"))
        #expect(rendered.contains("\\end{itemize}"))
    }
}

@Suite("LaTeX resume parsing")
struct LaTeXResumeParserTests {
    /// Everything here was a real defect against the first resume the parser was given.
    let skills = """
    \\begin{rSection}{TECHNICAL SKILLS}
    \\begin{minipage}{\\linewidth}\\small
    \\begin{tabular}{@{}p{0.20\\linewidth} p{0.78\\linewidth}}
        \\textbf{Languages} & Python, Swift, C++ \\\\[2pt]
        \\textbf{ML \\& Deep Learning} & PyTorch, TensorFlow \\\\[2pt]
    \\end{tabular}
    \\end{minipage}
    \\end{rSection}
    """

    func labelled(_ source: String) -> [(String, String)] {
        LaTeXResumeParser().parse(source).sections.flatMap { section in
            section.blocks.compactMap { block in
                if case .labelled(let label, let value) = block { return (label, value) }
                return nil
            }
        }
    }

    /// A two-column table extracts as "Languages ML & Deep Learning ..." with the values
    /// detached below, which is what an applicant tracking system reads. One labelled line per
    /// row keeps each label attached to its own values.
    @Test("a skills table becomes one labelled line per row")
    func tableBecomesLabelledLines() {
        let rows = labelled(skills)
        #expect(rows.count == 2)
        #expect(rows[0] == ("Languages", "Python, Swift, C++"))
    }

    /// An escaped ampersand is text, not a column separator. Splitting on it cut this label in
    /// half and left it reading "ML".
    @Test("an escaped ampersand stays inside the label")
    func escapedAmpersandSurvives() {
        #expect(labelled(skills)[1].0 == "ML & Deep Learning")
    }

    /// The column spec closes several braces before its own, so cutting at the first "}" leaves
    /// "p0.20 p0.78" glued to the first label.
    @Test("the column specification does not leak into the first label")
    func columnSpecStripped() {
        #expect(!labelled(skills)[0].0.contains("linewidth"))
        #expect(!labelled(skills)[0].0.contains("p0.20"))
    }

    /// "\\\\[2pt]" is row spacing and otherwise arrives as the start of the next label.
    @Test("row spacing is not read as content")
    func rowSpacingStripped() {
        #expect(!labelled(skills)[1].0.contains("2pt"))
    }

    @Test("layout wrappers do not become paragraphs")
    func wrappersDropped() {
        let paragraphs = LaTeXResumeParser().parse(skills).sections.flatMap { section in
            section.blocks.compactMap { block -> String? in
                if case .paragraph(let text) = block { return text }
                return nil
            }
        }
        #expect(!paragraphs.contains { $0.contains("minipage") })
    }

    @Test("a link keeps its label and drops its url")
    func hrefKeepsLabel() {
        let source = """
        \\begin{rSection}{CERTIFICATIONS}
        \\begin{itemize}
        \\item \\textbf{TensorFlow Developer Certificate} \\href{https://credential.net/x}{(Certificate)}
        \\end{itemize}
        \\end{rSection}
        """
        let text = LaTeXResumeParser().parse(source).sections[0].blocks.compactMap { block -> String? in
            if case .entry(let entry) = block { return entry.bullets.first?.text }
            return nil
        }.first
        #expect(text == "TensorFlow Developer Certificate (Certificate)")
    }
}

@Suite("PDF rendering")
struct ResumePDFRendererTests {
    func document(bullets: Int) -> ResumeDocument {
        ResumeDocument(
            name: "Rani Prasetyo",
            contactLines: ["+62812", "Sidoarjo, Indonesia", "rani@example.com"],
            sections: [
                .init(title: "SUMMARY", blocks: [.paragraph("AI engineer working on LLM systems.")]),
                .init(title: "TECHNICAL SKILLS", blocks: [
                    .labelled(label: "Languages", value: "Python, Swift, C++"),
                ]),
                .init(title: "PROJECTS", blocks: [
                    .entry(.init(heading: "AGARSCOPE", dates: "2025", bullets: (0..<bullets).map {
                        .init(slotID: "item-\($0)",
                              text: "Built a U2-Net segmentation stage for Petri dish detection reaching 99.5% Dice, then benchmarked five detection architectures for colony counting against laboratory data. Line \($0).")
                    })),
                ]),
            ]
        )
    }

    @Test("a normal resume renders to a PDF")
    func rendersPDF() throws {
        let data = try ResumePDFRenderer().render(document(bullets: 4))
        #expect(data.count > 1000)
        // Real PDF, not an image of one: an applicant tracking system needs the text.
        #expect(String(data: data.prefix(8), encoding: .ascii)?.hasPrefix("%PDF") == true)
    }

    /// The user's requirement, and the reason the renderer measures instead of just drawing.
    ///
    /// 40 bullets was the first guess at "too long" and turned out to fit in two pages at the
    /// default size, which is worth knowing: the ladder is rarely needed for a real resume.
    @Test("output stays within the page limit by tightening, not by dropping content")
    func staysWithinPageLimit() throws {
        // Found by measuring: 55 bullets still fits at the default size and 90 cannot fit at
        // any size, so the ladder is only exercised between those two.
        let long = document(bullets: 65)
        let renderer = ResumePDFRenderer(maxPages: 2)
        #expect(renderer.pageCount(long) > 2, "the untightened document should overflow")
        let data = try renderer.render(long)
        #expect(data.count > 1000)
    }

    /// Silently cutting bullets to fit would drop things the user chose to keep. When it truly
    /// cannot fit, it says so.
    @Test("an impossible document fails loudly rather than truncating")
    func impossibleDocumentThrows() {
        #expect(throws: ResumePDFRenderer.RenderError.self) {
            _ = try ResumePDFRenderer(maxPages: 1).render(document(bullets: 300))
        }
    }

    /// Applying reviewed suggestions has to land on the right bullet and only that one.
    @Test("an approved suggestion replaces exactly its own bullet")
    func suggestionAppliesToItsSlot() {
        var suggestion = Suggestion(
            id: "s1", anchorRange: AnchorRange(location: 0, length: 1, slotID: "item-1"),
            originalText: "old", proposedText: "REWRITTEN LINE", reason: "", evidenceIds: ["c1"]
        )
        suggestion.apply(.accepted)
        let updated = document(bullets: 3).applying([suggestion])
        guard case .entry(let entry) = updated.sections[2].blocks[0] else {
            Issue.record("expected an entry"); return
        }
        #expect(entry.bullets[1].text == "REWRITTEN LINE")
        #expect(entry.bullets[0].text.hasPrefix("Built a U2-Net"))
        #expect(entry.bullets[2].text.hasPrefix("Built a U2-Net"))
    }
}

@Suite("Plain text resume parsing")
struct PlainTextResumeParserTests {
    /// The shape a PDF extraction actually has, taken from a real one.
    let extracted = """
    RANI PRASETYO
    +628123456789 \u{22C4} Sidoarjo, East Java, Indonesia
    SUMMARY
    AI Engineer focused on Large Language Model systems and Computer Vision, with hands-on
    experience designing multi-stage pipelines.
    TECHNICAL SKILLS
    Languages ML & Deep Learning Infrastructure WORK EXPERIENCE
    Python, Swift, C++
    AI/ML Engineer - Apple Institute for AIML @ UC, Surabaya Apr 2026 - Dec 2026
    \u{2022} Developed and evaluated AI solutions across computer vision and NLP.
    \u{2022} Built LLM pipelines with structured outputs.
    PROJECTS
    DEWA FX - Algorithmic Gold Trading System
    \u{2022} Built an algorithmic trading system pairing a gradient-boosting ensemble.
    """

    func parse() -> PlainTextResumeParser.Result { PlainTextResumeParser().parse(extracted) }

    @Test("name, contact and sections come back")
    func basics() {
        let document = parse().document
        #expect(document.name == "RANI PRASETYO")
        #expect(document.contactLines.contains("+628123456789"))
        #expect(document.sections.map(\.title).contains("SUMMARY"))
    }

    /// The case that matters. A collapsed column layout welds the next heading onto the end of
    /// a table row, and without recovering it every job lands under the skills section.
    @Test("a heading welded to the end of a line is recovered and reported")
    func trailingHeadingRecovered() {
        let result = parse()
        #expect(result.document.sections.map(\.title).contains("WORK EXPERIENCE"))
        #expect(result.warnings.contains { $0.contains("WORK EXPERIENCE") })
    }

    /// "DEWA FX - Algorithmic Gold Trading System" opens with capitals and is a project, not a
    /// section. Treating any capitalised opening as a heading turns every project into one.
    @Test("a capitalised project name is not read as a section heading")
    func projectNameIsNotAHeading() {
        #expect(!parse().document.sections.map(\.title).contains("DEWA FX"))
    }

    @Test("bullets and dates survive")
    func entriesParsed() {
        let entries = parse().document.sections.flatMap { section in
            section.blocks.compactMap { block -> ResumeDocument.Entry? in
                if case .entry(let entry) = block { return entry }
                return nil
            }
        }
        #expect(entries.contains { $0.dates == "Apr 2026 - Dec 2026" })
        #expect(entries.flatMap(\.bullets).count >= 3)
    }

    /// A sentence broken across lines by the PDF must be rejoined, or half of it becomes its
    /// own paragraph.
    @Test("wrapped lines are rejoined")
    func wrappedLinesRejoined() {
        let paragraphs = parse().document.sections.flatMap { section in
            section.blocks.compactMap { block -> String? in
                if case .paragraph(let text) = block { return text }
                return nil
            }
        }
        #expect(paragraphs.contains { $0.contains("hands-on experience designing") })
    }
}

@Suite("Document selection")
struct DocumentSelectionTests {
    /// Someone gathering their evidence picks documents, not directories, so both have to work
    /// and several at once.
    @Test("files and folders can be mixed in one selection")
    func mixedSelection() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jobell-selection-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "resume".write(to: folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "notes".write(to: root.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        try "junk".write(to: root.appendingPathComponent("c.zip"), atomically: true, encoding: .utf8)

        let expanded = KnowledgeIndexer.expand([folder, root.appendingPathComponent("b.md")])
        #expect(expanded.map(\.lastPathComponent) == ["a.txt", "b.md"])
    }

    /// A file type nothing can read does not fail the whole selection, and is named rather than
    /// dropped. This test used to expect it filtered out of the expansion, which is how a
    /// folder's unreadable portfolio disappeared without ever being reported.
    @Test("unsupported files are named, not fatal and not dropped")
    func unsupportedNamed() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jobell-unsupported-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("archive.zip")
        try "x".write(to: archive, atomically: true, encoding: .utf8)

        #expect(KnowledgeIndexer.expand([root]).map(\.lastPathComponent) == ["archive.zip"])
        do {
            _ = try DocumentIngestor().extractText(from: archive)
            Issue.record("expected an unsupported-format error")
        } catch {
            #expect(error.localizedDescription.contains("archive.zip"))
        }
    }
}

@Suite("Collapsed table recovery")
struct CollapsedTableTests {
    let extracted = """
    NAME HERE
    SUMMARY
    An engineer.
    TECHNICAL SKILLS
    Languages ML & Deep Learning Infrastructure WORK EXPERIENCE
    Python, Swift, C++
    PyTorch, TensorFlow
    Docker, PostgreSQL
    AI/ML Engineer - Somewhere Apr 2026 - Dec 2026
    \u{2022} Did a thing.
    """

    func parse() -> PlainTextResumeParser.Result { PlainTextResumeParser().parse(extracted) }

    /// The values still belong to the section above the welded heading, and switching on sight
    /// filed every one of them under work experience.
    @Test("values stay in the section they belong to")
    func valuesStayPut() {
        let sections = parse().document.sections
        guard let skills = sections.first(where: { $0.title == "TECHNICAL SKILLS" }) else {
            Issue.record("no skills section"); return
        }
        let text = skills.blocks.compactMap { block -> String? in
            if case .paragraph(let value) = block { return value }
            return nil
        }
        #expect(text.contains("Python, Swift, C++"))
        #expect(text.contains("Docker, PostgreSQL"))
    }

    /// The run-together labels are proven damage, not content: that line is where the welded
    /// heading came from. Printing it puts a meaningless line on the resume.
    @Test("the run-together label row is left out")
    func brokenLabelRowDropped() {
        let paragraphs = parse().document.sections.flatMap { section in
            section.blocks.compactMap { block -> String? in
                if case .paragraph(let value) = block { return value }
                return nil
            }
        }
        #expect(!paragraphs.contains { $0.contains("Languages ML & Deep Learning") })
    }

    /// Dropped, but never silently: the user is told what was removed and how to avoid it.
    @Test("dropping it is reported, quoting what was removed")
    func dropIsReported() {
        let warnings = parse().warnings
        #expect(warnings.contains { $0.contains("Languages ML & Deep Learning") })
        #expect(warnings.contains { $0.contains("LaTeX") })
    }

    @Test("work experience still starts at its own first entry")
    func workExperienceIntact() {
        let sections = parse().document.sections
        guard let work = sections.first(where: { $0.title == "WORK EXPERIENCE" }) else {
            Issue.record("no work section"); return
        }
        let entries = work.blocks.compactMap { block -> ResumeDocument.Entry? in
            if case .entry(let entry) = block { return entry }
            return nil
        }
        #expect(entries.first?.dates == "Apr 2026 - Dec 2026")
    }
}

@Suite("Other people's resumes")
struct OtherResumeTests {
    /// The parser has to work for anyone, not for the one resume it was built against. Every
    /// case here is a different person's document shape.
    let webDeveloper = """
    BUDI SANTOSO
    +628111234567 \u{00B7} Bandung, Indonesia
    budi@example.com
    CORE STACK
    Frontend Backend Tooling Design EMPLOYMENT
    React, Next.js, TypeScript
    Node.js, Express, PostgreSQL
    Senior Frontend Engineer - Tokopedia, Jakarta Jan 2023 - Present
    \u{2022} Rebuilt the checkout flow in Next.js.
    """

    let nurse = """
    SITI RAHAYU
    siti@example.com
    PROFILE
    Registered nurse with eight years in intensive care.
    EXPERIENCE
    Senior ICU Nurse - RS Dr Soetomo, Surabaya Mar 2019 - Present
    \u{2022} Coordinated post-operative care for a 24-bed unit.
    """

    let acronyms = """
    DEWI KUSUMA
    dewi@example.com
    EXPERIENCE
    Backend Engineer - Bukalapak Feb 2021 - Present
    \u{2022} Served model predictions through a Python API
    \u{2022} Built retrieval over a vector store using RAG
    """

    /// A one-word section name welded to a table row. Requiring two words missed this entirely,
    /// and every job in that resume was filed under skills with no warning at all.
    @Test("a single-word section name welded to a line is recovered")
    func singleWordHeadingRecovered() {
        let result = PlainTextResumeParser().parse(webDeveloper)
        #expect(result.document.sections.map(\.title).contains("EMPLOYMENT"))
        // The warning quotes this document's own words, not any fixed text.
        #expect(result.warnings.contains { $0.contains("Frontend Backend Tooling Design") })
        #expect(result.warnings.contains { $0.contains("EMPLOYMENT") })
    }

    /// The other half of the same rule. Accepting any single upper-case word would turn
    /// "...through a Python API" into a section break.
    @Test("an acronym ending a line is not a section")
    func acronymIsNotASection() {
        let result = PlainTextResumeParser().parse(acronyms)
        #expect(result.document.sections.map(\.title) == ["EXPERIENCE"])
        #expect(result.warnings.isEmpty)
    }

    /// A resume with no table has nothing wrong with it and should be told so: no warnings at
    /// all, in any domain.
    @Test("a clean single-column resume produces no warnings")
    func cleanResumeIsSilent() {
        let result = PlainTextResumeParser().parse(nurse)
        #expect(result.warnings.isEmpty)
        #expect(result.document.sections.map(\.title) == ["PROFILE", "EXPERIENCE"])
        #expect(result.document.name == "SITI RAHAYU")
    }

    /// An email begins lower case, so it read as a continuation and was swallowed by the name.
    @Test("contact details are not absorbed into the name")
    func contactNotAbsorbed() {
        for source in [webDeveloper, nurse, acronyms] {
            let document = PlainTextResumeParser().parse(source).document
            #expect(!document.name.contains("@"))
            #expect(document.contactLines.contains { $0.contains("@") })
        }
    }
}

@Suite("Links and layout")
struct LinkAndLayoutTests {
    let source = """
    \\begin{rSection}{PROJECTS}
    \\textbf{AGARSCOPE - Colony Counting} \\href{https://drive.google.com/x}{(More Info)}
     \\begin{itemize}
        \\item Built a U2-Net segmentation stage \\href{https://example.com/paper}{(Paper)}.
     \\end{itemize}
    \\end{rSection}
    """

    /// A link that survives only as underlined text is decoration. A reviewer has to be able to
    /// open the project, so the url is carried as data rather than flattened away.
    @Test("hrefs survive parsing as label and url")
    func linksParsed() {
        let document = LaTeXResumeParser().parse(source)
        guard case .entry(let entry) = document.sections[0].blocks[0] else {
            Issue.record("expected an entry"); return
        }
        #expect(entry.headingLinks == [.init(label: "(More Info)", url: "https://drive.google.com/x")])
        #expect(entry.bullets[0].links.first?.url == "https://example.com/paper")
        // The label stays in the text; only the url is lifted out.
        #expect(entry.heading.contains("(More Info)"))
    }

    /// The point of carrying them: they have to be clickable in the finished document.
    @Test("links become clickable areas in the PDF")
    func linksBecomeAnnotations() throws {
        let document = LaTeXResumeParser().parse(source)
        let data = try ResumePDFRenderer().render(document)
        // A PDF with link annotations carries the target urls in its object stream.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("drive.google.com") || text.contains("example.com"))
    }

    @Test("a mailto link keeps only the address")
    func mailtoStripped() {
        let links = LaTeXResumeParser.links(in: "\\href{mailto:a@b.com}{a@b.com}")
        #expect(links.first?.url == "a@b.com")
    }
}

@Suite("Frame coordinates")
struct FrameCoordinateTests {
    /// The bug this guards: line origins come back relative to the path's bounding box, not the
    /// page. CTFrameDraw applies that offset itself and hand-drawn decoration does not, so every
    /// section rule landed 44pt low and struck through a paragraph four lines below its heading.
    @Test("line origins are relative to the path box, not the page")
    func originsAreRelativeToPath() {
        let text = NSAttributedString(string: "one\ntwo\n", attributes: [
            kCTFontAttributeName as NSAttributedString.Key:
                CTFontCreateWithName("Helvetica" as CFString, 12, nil),
        ])
        let bounds = CGRect(x: 44, y: 44, width: 500, height: 700)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(location: 0, length: 0),
            CGPath(rect: bounds, transform: nil), nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else {
            Issue.record("no lines"); return
        }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        // Relative to the box: x starts at 0, not at the 44pt left margin.
        #expect(origins[0].x == 0)
        // And y sits just under the box height, not just under the page top.
        #expect(origins[0].y < bounds.height)
        #expect(origins[0].y > bounds.height - 40)
    }
}

@Suite("Duplicate rewrites")
struct DuplicateRewriteTests {
    let evidence = ["c1": "Built LLM pipelines with structured outputs and prompt-level guardrails. "
        + "Built end-to-end AI pipelines, from data preparation and model training through "
        + "optimization and deployment to iOS and macOS with on-device inference."]

    /// Seen on the real resume: one bullet was rewritten into a copy of the next one, and the
    /// exported document carried the same sentence twice. Nothing is invented, so the claim
    /// checks pass it, and it is still wrong.
    @Test("a rewrite that copies another bullet is rejected")
    func duplicateRejected() {
        let other = "Built end-to-end AI pipelines, from data preparation and model training through optimization and deployment to iOS and macOS with on-device inference."
        let validator = TailoringValidator(evidenceChunks: evidence, otherLines: [
            "Built LLM pipelines with structured outputs and prompt-level guardrails.", other,
        ])
        let out = validator.validate(Suggestion(
            id: "s1", anchorRange: AnchorRange(location: 0, length: 1),
            originalText: "Built LLM pipelines with structured outputs and prompt-level guardrails.",
            proposedText: other, reason: "", evidenceIds: ["c1"]
        ))
        #expect(out.status == .rejected)
        #expect(out.rejectionReason?.contains("duplicates") == true)
    }

    /// Leaving a line as it stands is a legitimate answer and must not trip the check against
    /// itself.
    @Test("an unchanged line is not a duplicate of itself")
    func unchangedIsFine() {
        let line = "Built LLM pipelines with structured outputs and prompt-level guardrails."
        let validator = TailoringValidator(evidenceChunks: evidence, otherLines: [line])
        let out = validator.validate(Suggestion(
            id: "s1", anchorRange: AnchorRange(location: 0, length: 1),
            originalText: line, proposedText: line, reason: "", evidenceIds: ["c1"]
        ))
        #expect(out.rejectionReason == nil)
    }
}

@Suite("LaTeX export")
struct LaTeXExportTests {
    /// A resume class beside the template is part of the document. LaTeX looks for it next to
    /// the file it compiles, so without carrying it along the compile fails on line one with
    /// "File `resume.cls' not found" for something the user did in fact supply.
    @Test("class and style files travel with the template")
    func classFilesCopied() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jobell-export-\(UUID().uuidString)")
        let templateDirectory = root.appendingPathComponent("template")
        let output = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: templateDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "\\ProvidesClass{resume}".write(
            to: templateDirectory.appendingPathComponent("resume.cls"),
            atomically: true, encoding: .utf8)

        let template = ResumeTemplate(
            id: "t",
            rawSource: "\\documentclass{resume}\n\\begin{document}\n\\item Something.\n\\end{document}",
            sourceDirectory: templateDirectory)

        PDFExporter.copySupportFiles(of: template, into: output)

        let copied = FileManager.default.fileExists(
            atPath: output.appendingPathComponent("resume.cls").path)
        #expect(copied)
    }

    /// Export writes a copy and never touches the file the user chose.
    @Test("the original template file is not modified")
    func originalUntouched() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jobell-untouched-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = "\\documentclass{article}\n\\begin{document}\n\\item Original.\n\\end{document}"
        let templateFile = root.appendingPathComponent("resume.tex")
        try source.write(to: templateFile, atomically: true, encoding: .utf8)

        let template = ResumeTemplate(id: "t", rawSource: source, sourceDirectory: root)
        var suggestion = Suggestion(
            id: "s", anchorRange: AnchorRange(location: 0, length: 1, slotID: template.slots()[0].id),
            originalText: "Original.", proposedText: "Rewritten.", reason: "", evidenceIds: ["c1"])
        suggestion.apply(.accepted)
        _ = try? PDFExporter().export(
            template: template,
            session: TailoringSession(suggestions: [suggestion]),
            to: root.appendingPathComponent("built/r.pdf"))

        #expect(try String(contentsOf: templateFile, encoding: .utf8) == source)
    }
}

@Suite("Slot identity")
struct SlotIdentityTests {
    let source = """
    \\begin{rSection}{WORK EXPERIENCE}
    {\\bf Engineer} - Somewhere \\hfill {2024 - 2025}
     \\begin{itemize}
        \\itemsep -3pt {}
        \\item First thing done, described at some length so it is clearly one line.
        \\item Second thing done, also described at length to be unmistakable.
     \\end{itemize}
    \\end{rSection}
    \\begin{rSection}{PROJECTS}
    \\textbf{PROJECT ONE}
     \\begin{itemize}
        \\item Built a U\\textsuperscript{2}-Net segmentation stage for detection work.
     \\end{itemize}
    \\end{rSection}
    """

    /// Two independent passes over the same file assign slot ids: the parser, which produces
    /// the lines tailoring rewrites, and the template, which produces the slots export
    /// substitutes into. If they disagree, an approved line is written into the wrong bullet or
    /// silently into none, and nothing else in the pipeline would notice.
    @Test("parser lines and template slots agree, id for id")
    func idsAgree() {
        let slots = ResumeTemplate(id: "t", rawSource: source).slots()
        let lines = LaTeXResumeParser().parse(source).tailorableLines
        #expect(slots.count == lines.count)

        let byID = Dictionary(slots.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        for line in lines {
            guard let slotID = line.anchorRange.slotID, let slotText = byID[slotID] else {
                Issue.record("line has no matching slot: \(line.text)"); continue
            }
            // The template keeps LaTeX markup and the parser does not, so both are flattened
            // before comparing: "U\textsuperscript{2}-Net" and "U2-Net" are the same line.
            func key(_ text: String) -> String {
                LaTeXResumeParser.stripMarkup(text).lowercased().filter { $0.isLetter || $0.isNumber }
            }
            #expect(key(slotText) == key(line.text), "slot \(slotID) does not match its line")
        }
    }

    /// The consequence, checked directly: an approved rewrite lands on its own bullet.
    @Test("an approved rewrite substitutes into the right slot")
    func substitutionLandsCorrectly() {
        let template = ResumeTemplate(id: "t", rawSource: source)
        let lines = LaTeXResumeParser().parse(source).tailorableLines
        var suggestion = Suggestion(
            id: "s", anchorRange: lines[1].anchorRange,
            originalText: lines[1].text, proposedText: "REWRITTEN SECOND LINE",
            reason: "", evidenceIds: ["c1"])
        suggestion.apply(.accepted)

        let rendered = PDFExporter().render(template: template, suggestions: [suggestion])
        #expect(rendered.contains("\\item REWRITTEN SECOND LINE"))
        #expect(rendered.contains("\\item First thing done"))
        #expect(rendered.contains("U\\textsuperscript{2}-Net"))
    }
}

@Suite("Built-in LaTeX template")
struct BuiltInTemplateTests {
    let resume = ResumeDocument(
        name: "Rani Prasetyo",
        contactLines: ["+62812", "rani@example.com"],
        sections: [
            .init(title: "SUMMARY", blocks: [.paragraph("AI engineer working on 100% of things.")]),
            .init(title: "TECHNICAL SKILLS", blocks: [
                .labelled(label: "ML & Deep Learning", value: "PyTorch, TensorFlow"),
            ]),
            .init(title: "PROJECTS", blocks: [
                .entry(.init(
                    heading: "AGARSCOPE (More Info)",
                    headingLinks: [.init(label: "(More Info)", url: "https://example.com/a")],
                    dates: "2025",
                    bullets: [.init(slotID: "item-0", text: "Reached 99.5% Dice & 99.1% IoU.")])),
            ]),
        ])

    /// The point of it: someone with no .tex file still gets LaTeX typesetting.
    @Test("a parsed resume becomes a compilable document")
    func producesDocument() {
        let tex = BuiltInLaTeXTemplate.document(from: resume)
        #expect(tex.contains("\\documentclass"))
        #expect(tex.contains("\\begin{document}"))
        #expect(tex.contains("\\end{document}"))
        #expect(tex.contains("Rani Prasetyo"))
    }

    /// One stray percent comments out the rest of a line and the document loses its ending, so
    /// every character that means something to LaTeX has to stop meaning it.
    @Test("user text is escaped")
    func escaping() {
        let tex = BuiltInLaTeXTemplate.document(from: resume)
        #expect(tex.contains("100\\% of things"))
        #expect(tex.contains("99.5\\% Dice \\& 99.1\\% IoU"))
        #expect(!tex.contains("100% of things"))
    }

    /// Links have to survive as links, and the label inside \href must be the escaped form so
    /// it matches the text around it.
    @Test("links become href commands")
    func links() {
        let tex = BuiltInLaTeXTemplate.document(from: resume)
        #expect(tex.contains("\\href{https://example.com/a}{\\underline{(More Info)}}"))
    }

    @Test("dates are pushed to the right margin by the template, not by hand")
    func dates() {
        #expect(BuiltInLaTeXTemplate.document(from: resume).contains("\\entry{"))
        #expect(BuiltInLaTeXTemplate.document(from: resume).contains("{2025}"))
    }

    /// The preamble may not depend on a class file the user has to supply, since the whole
    /// point is working without one.
    @Test("the preamble is self-contained")
    func selfContained() {
        let tex = BuiltInLaTeXTemplate.document(from: resume)
        #expect(tex.contains("\\documentclass[10pt,a4paper]{article}"))
        #expect(!tex.contains("{resume}"))
    }
}

@Suite("Posting store")
struct PostingStoreTests {
    func store() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jobell-postings-\(UUID().uuidString).store")
        return url
    }

    @MainActor
    func seed(_ url: URL, _ postings: [(String, String, String?)]) throws {
        let container = try PostingStore.container(at: url)
        let context = ModelContext(container)
        for (index, posting) in postings.enumerated() {
            context.insert(StoredJobPosting(
                id: posting.0,
                source: "test",
                capturedAt: Date().addingTimeInterval(Double(index)),
                title: "Role",
                company: posting.1,
                applyDeadline: posting.2,
                eligibilityOutcome: "pass"))
        }
        try context.save()
    }

    /// The widget's order: soonest deadline first, undated last. An undated posting is not
    /// less important, there is simply nothing to count down to (brief 13, 17).
    @MainActor
    @Test("unapplied postings sort by deadline, undated last")
    func sorting() throws {
        let url = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        try seed(url, [
            ("late", "Tokopedia", "2026-09-20"),
            ("none", "Xendit", nil),
            ("soon", "Gojek", "2026-09-12"),
        ])
        let ids = try PostingStore.unapplied(at: url, limit: 10).map(\.id)
        #expect(ids == ["soon", "late", "none"])
    }

    /// What the widget button does, and the whole reason the store is shared between processes.
    @MainActor
    @Test("marking applied removes it from the list")
    func marking() throws {
        let url = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        try seed(url, [("a", "Gojek", "2026-09-12"), ("b", "Xendit", nil)])

        try PostingStore.markApplied(id: "a", at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).map(\.id) == ["b"])
    }

    /// A posting with no deadline reports none rather than a filled-in date (brief 13).
    @MainActor
    @Test("a missing deadline stays missing")
    func noDeadlineStaysNil() throws {
        let url = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        try seed(url, [("none", "Xendit", nil)])
        #expect(try PostingStore.unapplied(at: url, limit: 10)[0].deadline == nil)
    }

    /// Marking an id that is not there does nothing rather than failing, since a widget can
    /// outlive the row it was showing.
    @MainActor
    @Test("marking an unknown id is harmless")
    func unknownIDHarmless() throws {
        let url = try store()
        defer { try? FileManager.default.removeItem(at: url) }
        try seed(url, [("a", "Gojek", nil)])
        try PostingStore.markApplied(id: "gone", at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).count == 1)
    }
}
