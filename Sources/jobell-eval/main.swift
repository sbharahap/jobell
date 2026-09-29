import Foundation
import JobellKit

/// CLI bridge between the Python eval harness and the real on-device model.
///
/// This exists so the harness measures the model that actually ships in the app rather than a
/// stand-in (brief 2.2). Python orchestrates the run and computes metrics; every model call
/// happens here, through the same JobellKit code the app uses.

struct Output: Codable {
    var itemID: String
    var ok: Bool
    var error: String?
    var sourceCharacters: Int
    var ocrMS: Int?
    var timings: JobExtractor.Timings?
    var promptVersion: String
    /// Which model answered: the system model unless an experiment put another one behind it.
    var model: String = ModelSessions.modelName
    /// Stages the safety system refused. Recorded per item so an eval run can separate a field
    /// the model got wrong from one it was never allowed to read (brief 7.3).
    var refusedStages: [String]?
    var extraction: JobExtraction?
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(2)
}

func emit(_ output: Output) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(output) else { fail("could not encode output") }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write("\n".data(using: .utf8)!)
}

let args = CommandLine.arguments
installLocalModelIfRequested()

if args.count == 3, args[1] == "--eligibility-only" {
    let text = try String(contentsOfFile: args[2], encoding: .utf8)
    let r = try await JobExtractor().extractEligibilityOnly(from: text)
    print("\(r.eligibility.rawValue) region='\(r.regionLabel ?? "")' signals=\(r.signals.count)")
    exit(0)
}

if args.count == 3, args[1] == "--tokens" {
    let ingestor = DocumentIngestor()
    let url = URL(fileURLWithPath: args[2])
    let text = try ingestor.extractText(from: url)
    let pieces = SemanticChunker().chunk(text, documentKind: DocumentIngestor.inferKind(from: url.lastPathComponent))
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    var worstRatio = 0.0
    for piece in pieces {
        let words = SemanticChunker.wordCount(piece.text)
        let tokens = try embedder.tokenCount(piece.text)
        let ratio = Double(tokens) / Double(max(words, 1))
        worstRatio = max(worstRatio, ratio)
        let flag = tokens >= embedder.maximumTokens ? "  TRUNCATED" : ""
        if tokens > 200 || !flag.isEmpty {
            print(String(format: "  [%3d] %3dw -> %3dt  ratio %.2f%@", piece.order, words, tokens, ratio, flag as NSString))
        }
    }
    print(String(format: "worst words->tokens ratio: %.2f  (limit %d tokens)", worstRatio, embedder.maximumTokens))
    exit(0)
}

if args.count >= 2, args[1] == "--ingest" {
    // Every path after the flag: files, folders, or a mix, the same as the app's picker.
    let selection = args.count >= 3
        ? args[2...].map { URL(fileURLWithPath: $0) }
        : [URL(fileURLWithPath: "datasets/documents")]
    let storeURL = KnowledgeStore.defaultURL()
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    let store = try KnowledgeStore(url: storeURL)
    let report = try await KnowledgeIndexer(store: store, embedder: embedder).ingest(files: selection)
    print("documents: \(report.documents)  chunks: \(report.chunks)  embedMS: \(report.embedMS)")
    print("embedding dimension: \(embedder.dimension)  token limit: \(embedder.maximumTokens)")
    print("chunks that hit the token limit: \(report.truncatedChunks)")
    for skip in report.skipped { print("  skipped \(skip.filename): \(skip.reason)") }
    exit(0)
}

if args.count >= 3, args[1] == "--builtin-pdf" {
    // Any resume format in, LaTeX quality out, using the built-in template.
    let input = URL(fileURLWithPath: args[2])
    let document: ResumeDocument
    if input.pathExtension.lowercased() == "tex" {
        document = LaTeXResumeParser().parse(try String(contentsOf: input, encoding: .utf8))
    } else {
        let result = PlainTextResumeParser().parse(
            try DocumentIngestor().extractText(from: input),
            links: DocumentIngestor.extractLinks(from: input))
        for warning in result.warnings { print("PERINGATAN: \(warning)") }
        document = result.document
    }
    let out = URL(fileURLWithPath: args.count >= 4 ? args[3] : "resume-builtin.pdf")
    let template = ResumeTemplate(id: "builtin", rawSource: BuiltInLaTeXTemplate.document(from: document))
    do {
        let url = try PDFExporter().export(
            template: template, session: TailoringSession(suggestions: []), to: out)
        print("wrote \(url.path)")
    } catch {
        print("GAGAL: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

if args.count >= 3, args[1] == "--latex-pdf" {
    // Substitutes nothing and compiles the template as-is, to check the engine and the
    // document before any tailoring is involved.
    let input = URL(fileURLWithPath: args[2])
    let template = ResumeTemplate(
        id: "user",
        rawSource: try String(contentsOf: input, encoding: .utf8),
        sourceDirectory: input.deletingLastPathComponent())
    let out = URL(fileURLWithPath: args.count >= 4 ? args[3] : "resume-latex.pdf")
    guard let engine = PDFExporter.locateEngine() else {
        print("tidak ada engine LaTeX")
        exit(1)
    }
    print("engine: \(engine.path)")
    // Optional: swap one slot's text, to prove substitution and compilation together.
    var suggestions: [Suggestion] = []
    if args.count >= 6, args[4] == "--replace" {
        let slots = template.slots()
        if let index = Int(args[5]), index < slots.count {
            var suggestion = Suggestion(
                id: "s", anchorRange: AnchorRange(location: 0, length: 1, slotID: slots[index].id),
                originalText: slots[index].text,
                proposedText: args.count >= 7 ? args[6] : "SUBSTITUTED LINE",
                reason: "", evidenceIds: ["c1"]
            )
            suggestion.apply(.accepted)
            suggestions.append(suggestion)
        }
    }
    let session = TailoringSession(suggestions: suggestions)
    do {
        let url = try PDFExporter().export(template: template, session: session, to: out)
        print("wrote \(url.path)")
    } catch {
        print("GAGAL: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

if args.count >= 3, args[1] == "--render-pdf" {
    let input = URL(fileURLWithPath: args[2])
    let document: ResumeDocument
    if input.pathExtension.lowercased() == "tex" {
        document = LaTeXResumeParser().parse(try String(contentsOf: input, encoding: .utf8))
    } else {
        let result = PlainTextResumeParser().parse(try DocumentIngestor().extractText(from: input))
        for warning in result.warnings { print("PERINGATAN: \(warning)") }
        document = result.document
    }
    let out = URL(fileURLWithPath: args.count >= 4 ? args[3] : "resume.pdf")
    let renderer = ResumePDFRenderer(maxPages: 2)
    do {
        let data = try renderer.render(document)
        try data.write(to: out)
        print("wrote \(out.path)  \(data.count) bytes")
        print("pages at default style: \(renderer.pageCount(document))")
    } catch {
        print("FAILED: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

if args.count == 3, args[1] == "--parse-resume" {
    let url = URL(fileURLWithPath: args[2])
    let doc: ResumeDocument
    if url.pathExtension.lowercased() == "tex" {
        doc = LaTeXResumeParser().parse(try String(contentsOf: url, encoding: .utf8))
    } else {
        let text = try DocumentIngestor().extractText(from: url)
        let result = PlainTextResumeParser().parse(text)
        for warning in result.warnings { print("PERINGATAN: \(warning)") }
        doc = result.document
    }
    print("NAMA: \(doc.name)")
    for line in doc.contactLines { print("  kontak: \(line)") }
    for section in doc.sections {
        print("\n== \(section.title)")
        for block in section.blocks {
            switch block {
            case .paragraph(let text):
                print("  paragraf: \(text.prefix(80))...")
            case .labelled(let label, let value):
                print("  \(label): \(value.prefix(70))")
            case .entry(let entry):
                let dates = entry.dates.map { "  [\($0)]" } ?? ""
                print("  entri: \(entry.heading)\(dates)")
                if let sub = entry.subheading { print("         \(sub.prefix(70))") }
                for bullet in entry.bullets { print("       - [\(bullet.slotID)] \(bullet.text.prefix(70))") }
            }
        }
    }
    exit(0)
}

if args.count == 3, args[1] == "--slot-check" {
    // The two paths must agree, or an approved line lands in the wrong bullet.
    let url = URL(fileURLWithPath: args[2])
    let source = try String(contentsOf: url, encoding: .utf8)
    let slots = ResumeTemplate(id: "t", rawSource: source).slots()
    let lines = LaTeXResumeParser().parse(source).tailorableLines

    var mismatches = 0
    let slotByID = Dictionary(slots.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
    for line in lines {
        guard let slotID = line.anchorRange.slotID else {
            print("BARIS TANPA SLOT: \(line.text.prefix(60))"); mismatches += 1; continue
        }
        guard let slotText = slotByID[slotID] else {
            print("SLOT TIDAK ADA: \(slotID)"); mismatches += 1; continue
        }
        // The template keeps LaTeX markup and the parser does not, so both sides are flattened
        // the same way before comparing. Without this, "U\textsuperscript{2}-Net" and "U2-Net"
        // read as different lines when they are the same one.
        func key(_ s: String) -> String {
            LaTeXResumeParser.stripMarkup(s).lowercased().filter { $0.isLetter || $0.isNumber }
        }
        if !key(slotText).contains(key(line.text).prefix(40)) {
            print("TIDAK COCOK \(slotID):")
            print("   template: \(slotText.prefix(70))")
            print("   parser  : \(line.text.prefix(70))")
            mismatches += 1
        }
    }
    print("slot template: \(slots.count)  baris parser: \(lines.count)  tidak cocok: \(mismatches)")
    exit(mismatches == 0 ? 0 : 1)
}

if args.count == 3, args[1] == "--slots" {
    let source = try String(contentsOfFile: args[2], encoding: .utf8)
    let template = ResumeTemplate(id: "user", rawSource: source)
    let slots = template.slots()
    print("slot yang bisa diganti: \(slots.count)")
    for slot in slots {
        print("  [\(slot.id)] \(slot.text.prefix(90))")
    }
    exit(0)
}

if args.count >= 3, args[1] == "--tailor" {
    // Reads JSON on stdin: {"requirements": [...], "lines": [...]}, writes every suggestion
    // including the ones the validator threw out, because that count is the measurement.
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
    let candidates = try store.candidates()

    struct TailorInput: Codable { let requirements: [String]; let lines: [String] }
    var raw = ""
    while let line = readLine(strippingNewline: false) { raw += line }
    let input = try JSONDecoder().decode(TailorInput.self, from: Data(raw.utf8))

    var offset = 0
    var lines: [ResumeLine] = []
    for text in input.lines {
        lines.append(ResumeLine(text: text, anchorRange: AnchorRange(location: offset, length: text.count)))
        offset += text.count + 1
    }

    let suggestions = try await ResumeTailor(embedder: embedder)
        .suggestIncludingRejected(lines: lines, requirements: input.requirements, against: candidates)

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    for suggestion in suggestions {
        FileHandle.standardOutput.write(try encoder.encode(suggestion))
        FileHandle.standardOutput.write("\n".data(using: .utf8)!)
    }
    exit(0)
}

if args.count >= 3, args[1] == "--judge" {
    // Reads one requirement per line on stdin, writes one judged result per line.
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
    let candidates = try store.candidates()
    let matcher = SkillMatcher(embedder: embedder)

    var skills: [String] = []
    while let line = readLine(strippingNewline: true) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { skills.append(trimmed) }
    }
    // Written as each one finishes. A run of 77 requirements that dies on the last of them
    // must not throw away the 76 that worked.
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var judged = 0, failed = 0, downgraded = 0
    let start = ContinuousClock.now

    for skill in skills {
        do {
            let result = try await matcher.judge(skill: skill, against: candidates)
            FileHandle.standardOutput.write(try encoder.encode(result))
            FileHandle.standardOutput.write("\n".data(using: .utf8)!)
            judged += 1
            if result.downgradeReason != nil { downgraded += 1 }
        } catch {
            // Reported, never silently skipped (brief 10). The harness counts these apart from
            // judgements so a crash cannot be mistaken for a verdict.
            failed += 1
            FileHandle.standardError.write(
                "FAILED \(skill): \(error.localizedDescription)\n".data(using: .utf8)!
            )
        }
    }
    let elapsed = start.duration(to: .now)
    let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    FileHandle.standardError.write(
        "judged \(judged) skills, \(failed) failed, \(downgraded) downgraded, \(ms)ms\n"
            .data(using: .utf8)!
    )
    exit(0)
}

if args.count >= 2, args[1] == "--export-chunks" {
    let out = URL(fileURLWithPath: args.count >= 3 ? args[2] : "datasets/retrieval/chunks.json")
    let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
    struct ExportedChunk: Codable {
        let id: String, document: String, sectionLabel: String, text: String
        let pageNumber: Int?, order: Int
    }
    let chunks = try store.chunks().map {
        ExportedChunk(
            id: $0.id, document: $0.document?.filename ?? "unknown",
            sectionLabel: $0.sectionLabel, text: $0.text,
            pageNumber: $0.pageNumber, order: $0.order
        )
    }
    try FileManager.default.createDirectory(
        at: out.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(chunks).write(to: out)
    print("wrote \(chunks.count) chunks to \(out.path)")
    exit(0)
}

if args.count >= 3, args[1] == "--retrieve" {
    // Batch mode for the harness: reads queries as JSON lines on stdin, writes ranked
    // chunk ids per query. One process start, one model load, however many queries.
    let limit = Int(args[2]) ?? 5
    // Optional third argument lets the harness sweep the weight without a rebuild.
    let weight = args.count >= 4 ? (Double(args[3]) ?? 0.7) : 0.7
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
    let candidates = try store.candidates()
    let search = HybridSearch(semanticWeight: weight)

    struct Ranked: Codable { let query: String; let hits: [EvidenceHit] }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]

    while let line = readLine(strippingNewline: true) {
        let query = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { continue }
        let hits = search.search(
            query: query, queryEmbedding: try embedder.embed(query),
            in: candidates, limit: limit
        )
        let data = try encoder.encode(Ranked(query: query, hits: hits))
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write("\n".data(using: .utf8)!)
    }
    exit(0)
}

if args.count >= 3, args[1] == "--search" {
    let query = args[2]
    let embedder = try ContextualEmbedder()
    try await embedder.prepare()
    let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
    let candidates = try store.candidates()
    let hits = HybridSearch().search(
        query: query, queryEmbedding: try embedder.embed(query), in: candidates, limit: 5
    )
    print("query: \(query)   over \(candidates.count) chunks")
    for (rank, hit) in hits.enumerated() {
        let page = hit.pageNumber.map { "p\($0)" } ?? "-"
        print(String(format: "%d. [%.3f  sem %.3f  bm25 %.2f] %@ %@ %@",
                     rank + 1, hit.score, hit.semanticScore, hit.keywordScore,
                     hit.chunkID as NSString, hit.sectionLabel as NSString, page as NSString))
        print("     \(hit.text.replacingOccurrences(of: "\n", with: " ").prefix(150))")
    }
    exit(0)
}

if args.count == 3, args[1] == "--chunk" {
    let ingestor = DocumentIngestor()
    let url = URL(fileURLWithPath: args[2])
    let text = try ingestor.extractText(from: url)
    let kind = DocumentIngestor.inferKind(from: url.lastPathComponent)
    let pieces = SemanticChunker().chunk(text, documentKind: kind)
    print("file: \(url.lastPathComponent)  kind: \(kind.rawValue)  chars: \(text.count)  chunks: \(pieces.count)")
    for piece in pieces {
        let words = SemanticChunker.wordCount(piece.text)
        let preview = piece.text.replacingOccurrences(of: "\n", with: " ").prefix(110)
        let page = piece.pageNumber.map { "p\($0)" } ?? "-"
        print(String(format: "  [%3d] %-24@ %-4@ %3dw  %@", piece.order, piece.sectionLabel as NSString, page as NSString, words, String(preview) as NSString))
    }
    exit(0)
}

if args.count >= 3, args[1] == "--detect" {
    var inputs: [String] = []
    for a in args.dropFirst(2) { if a.hasPrefix("--") { break }; inputs.append(a) }
    let text = inputs[0].hasSuffix(".txt")
        ? (try String(contentsOfFile: inputs[0], encoding: .utf8))
        : (try await ScreenshotOCR.recognizeText(at: inputs.map { URL(fileURLWithPath: $0) }))
    let d = LanguageGate.detect(text)
    print("detected=\(d.displayName) code=\(d.languageCode ?? "-") confidence=\(String(format: "%.2f", d.confidence)) supported=\(d.isSupported)")
    exit(0)
}

if args.count >= 3, args[1] == "--budget" {
    var inputs: [String] = []
    for a in args.dropFirst(2) { if a.hasPrefix("--") { break }; inputs.append(a) }
    let text = inputs[0].hasSuffix(".txt")
        ? (try String(contentsOfFile: inputs[0], encoding: .utf8))
        : (try await ScreenshotOCR.recognizeText(at: inputs.map { URL(fileURLWithPath: $0) }))
    for (stage, instructions, prompt, schema) in Prompts.debugStages(for: text) {
        if let e = await ContextBudget.estimate(instructions: instructions, prompt: prompt, schema: schema) {
            print("\(stage): instructions=\(e.instructions) prompt=\(e.prompt) schema=\(e.schema) used=\(e.used)/\(e.contextSize) fits=\(e.fits)")
        } else {
            print("\(stage): token counting unavailable on this OS")
        }
    }
    exit(0)
}

if args.count == 2, args[1] == "--prompts" {
    print("=== INSTRUCTIONS ===")
    print(Prompts.debugEligibilityInstructions)
    print("=== PAYLOAD PREFIX ===")
    print(Prompts.debugEligibilityReadingGuide)
    exit(0)
}

if args.count >= 2, args[1] == "--postings" {
    // Inspect and drive the widget's data from the command line, so the widget can be tested
    // without needing the whole analysis pipeline to have run first.
    let url = KnowledgeStore.defaultURL()
    let sub = args.count >= 3 ? args[2] : "list"

    switch sub {
    case "list":
        let all = try PostingStore.unapplied(at: url, limit: 50)
        print("belum di-apply: \(all.count)")
        for posting in all {
            let deadline = posting.deadline.map {
                ISO8601DateFormatter().string(from: $0).prefix(10)
            } ?? "tanpa deadline"
            // Printed so a reminder can be checked from here rather than by opening Reminders
            // and hoping. An identifier means one was scheduled and survives re-tracking.
            let reminder = posting.reminderID == nil ? "" : "  [reminder]"
            print("  [\(posting.id)] \(posting.company) — \(posting.title)  \(deadline)\(reminder)")
        }

    case "add":
        guard args.count >= 6 else {
            print("usage: --postings add <id> <company> <title> [YYYY-MM-DD]")
            exit(2)
        }
        let store = try await KnowledgeStore(url: url)
        let posting = StoredJobPosting(
            id: args[3], source: "manual", title: args[5], company: args[4],
            applyDeadline: args.count >= 7 ? args[6] : nil,
            eligibilityOutcome: "pass")
        await store.context.insert(posting)
        try await store.context.save()
        print("ditambahkan: \(args[3])")

    case "applied":
        guard args.count >= 4 else { print("usage: --postings applied <id>"); exit(2) }
        try PostingStore.markApplied(id: args[3], at: url)
        print("ditandai sudah apply: \(args[3])")

    default:
        print("sub-perintah tidak dikenal")
        exit(2)
    }
    exit(0)
}

if args.count == 2, args[1] == "--import-legacy" {
    let store = try await KnowledgeStore(url: KnowledgeStore.defaultURL())
    let moved = await store.importLegacyStoreIfEmpty()
    print(moved > 0
        ? "dipindahkan \(moved) passage dari store lama"
        : "tidak ada yang perlu dipindahkan")
    print("total sekarang: \(try await store.chunks().count)")
    exit(0)
}

if args.count == 2, args[1] == "--where" {
    print("store: \(KnowledgeStore.defaultURL().path)")
    let group = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: KnowledgeStore.appGroupIdentifier)
    print("group container: \(group?.path ?? "tidak tersedia")")
    let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Jobell/knowledge.store")
    print("store lama: \(legacy.path) ada=\(FileManager.default.fileExists(atPath: legacy.path))")
    exit(0)
}

if args.count == 2, args[1] == "--check" {
    do {
        try JobExtractor.assertModelAvailable()
        print("available")
    } catch {
        print("unavailable: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

guard args.count >= 3 else {
    fail("""
    usage:
      jobell-eval --text  <file.txt>  [--id <item-id>]
      jobell-eval --image <file.png> [more.png ...] [--id <item-id>]
      jobell-eval --ocr   <file.png> [more.png ...]   # OCR only, prints recognized text
      jobell-eval --check                       # report model availability
    """)
}

let mode = args[1]

/// Everything between the mode and the first flag is an input path, so a carousel is passed as
/// `--image a.png b.png c.png` in reading order (brief 1).
var paths: [String] = []
for argument in args.dropFirst(2) {
    if argument.hasPrefix("--") { break }
    paths.append(argument)
}
guard let path = paths.first else { fail("no input path given") }

var itemID = URL(fileURLWithPath: path).lastPathComponent
if let idIndex = args.firstIndex(of: "--id"), idIndex + 1 < args.count {
    itemID = args[idIndex + 1]
}

if mode == "--ocr" {
    do {
        let text = try await ScreenshotOCR.recognizeText(at: paths.map { URL(fileURLWithPath: $0) })
        print(text)
        exit(0)
    } catch {
        fail(error.localizedDescription)
    }
}

var ocrMS: Int?
var source = ""

switch mode {
case "--text":
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        fail("could not read \(path)")
    }
    source = text
case "--image":
    let start = ContinuousClock.now
    do {
        source = try await ScreenshotOCR.recognizeText(at: paths.map { URL(fileURLWithPath: $0) })
    } catch {
        emit(Output(
            itemID: itemID, ok: false, error: error.localizedDescription,
            sourceCharacters: 0, ocrMS: nil, timings: nil,
            promptVersion: Prompts.version, refusedStages: nil, extraction: nil
        ))
        exit(1)
    }
    let elapsed = start.duration(to: .now)
    ocrMS = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
default:
    fail("unknown mode \(mode)")
}

do {
    let images = mode == "--image" ? paths.map { URL(fileURLWithPath: $0) } : []
    let result = try await JobExtractor().extract(from: source, images: images)
    emit(Output(
        itemID: itemID, ok: true, error: nil,
        sourceCharacters: source.count, ocrMS: ocrMS, timings: result.timings,
        promptVersion: Prompts.version,
        refusedStages: result.refusedStages.isEmpty ? nil : result.refusedStages,
        extraction: result.extraction
    ))
} catch {
    emit(Output(
        itemID: itemID, ok: false, error: error.localizedDescription,
        sourceCharacters: source.count, ocrMS: ocrMS, timings: nil,
        promptVersion: Prompts.version, refusedStages: nil, extraction: nil
    ))
    exit(1)
}
