import Foundation
import Observation
import OSLog
import WidgetKit
import JobellKit

/// The app wrote nothing to the system log, so a screen that sat on "Reading the posting"
/// forever gave no way to tell a hang from slow work. Every long-running step now says when it
/// started and when it ended.
let log = Logger(subsystem: "com.sbharahap.Jobell", category: "flow")

/// State for the resume review screen.
///
/// Every decision goes through `decide`, so `finalText` can never drift from what the user chose,
/// and the export gate is computed from the same session the document is rendered from.
@MainActor
@Observable
final class ReviewModel {
    /// Setup and review are separate phases, and naming them separately matters.
    ///
    /// An earlier version used one "ready" for both, so adding documents or choosing a resume
    /// threw the user straight into an empty review screen with nothing to review.
    enum Stage {
        /// Choosing documents, a resume, and the requirements.
        case setup
        case working(String)
        case failed(String)
        /// Suggestions exist and are being decided.
        case reviewing
    }

    var stage: Stage = .setup
    var document: ResumeDocument?
    var session = TailoringSession(suggestions: [])
    var templateURL: URL?
    /// Set when the resume came from LaTeX. Export then substitutes into the user's own
    /// template and compiles it, which keeps their layout exactly rather than rebuilding it.
    var latexTemplate: ResumeTemplate?
    /// Requirements from the posting being tailored against. Typed in for now; a later screen
    /// will fill this from an analysed posting.
    var requirements: String = ""

    // MARK: - The posting

    /// The posting's own text, however it arrived. Kept because the id is a fingerprint of it,
    /// so re-analysing the same posting updates one row instead of adding another.
    var postingText: String = ""
    var postingKind = "paste"
    var postingImageURLs: [URL] = []
    /// What analysis found. nil until a posting has been analysed.
    var extraction: JobExtraction?
    var postingMessage: String?
    /// Things the user must not skim past, kept apart from the neutral summary.
    ///
    /// A refused eligibility stage means the posting's work-authorisation wording was never
    /// read. Shown in the same grey as a count of requirements, it reads as a footnote, and
    /// someone could take an unread posting for one that raised no objection (brief 12).
    var postingWarnings: [String] = []
    var lastResult: JobExtractor.Result?

    // MARK: - Job boards (brief 11, decision 7)

    var feedPostings: [FeedPosting] = []
    var feedProblems: [String] = []
    var isSearchingFeeds = false
    /// The board a loaded posting came from, credited and linked back to wherever it is shown -
    /// both Remote OK's and Remotive's terms require it.
    var feedSource: FeedPosting?

    func findPostings() async {
        isSearchingFeeds = true
        let outcome = await JobFeed.find()
        feedPostings = outcome.postings
        feedProblems = outcome.problems
        isSearchingFeeds = false
        log.info("feeds: \(outcome.postings.count, privacy: .public) matching, \(outcome.problems.count, privacy: .public) problems")
    }

    /// Puts a board's posting into the posting box. Not analysed yet: the user decides that.
    func load(_ posting: FeedPosting) {
        postingText = posting.postingText
        postingKind = "feed:\(posting.source.rawValue)"
        postingImageURLs = []
        feedSource = posting
        extraction = nil
        lastResult = nil
        postingWarnings = []
        pointChecks = []
        isTracked = false
        reminderScheduled = false
        reminderMessage = nil
        postingMessage = "Loaded from \(posting.source.name). Analyse it when you are ready."
    }
    /// Why the model cannot be used right now, shown before the user presses anything. Nil when it
    /// is ready. Re-read whenever the app returns to the foreground, since a download finishes
    /// while the app is in the background.
    var modelUnavailable: String?

    func refreshModelReadiness() {
        modelUnavailable = ModelReadiness.explanation()
    }
    /// Set once the user takes the tracking decision, so the button can say it is done.
    var isTracked = false

    // MARK: - Requirement points against the documents

    /// One requirement point and what checking it produced (option A, 2026-09-13).
    struct PointCheck: Identifiable {
        var id: String { point.text + (point.isPreferred ? "#preferred" : "") }
        let point: RequirementPoint
        /// One result per named skill in the point, or a single result for the point itself when
        /// it names nothing (a vocabulary concept, or the user's to judge).
        let results: [SkillResult]
    }

    var pointChecks: [PointCheck] = []
    var pointProgress: String?
    /// Chunk text by id, so a result's evidence can be quoted rather than referred to.
    var passages: [String: String] = [:]

    // MARK: - Reminder

    var reminderLead: ReminderPlanner.Lead = .threeDays
    var reminderManualDate = Date().addingTimeInterval(86_400)
    /// The plan awaiting the user's yes. Nothing is written to Reminders while this is set.
    var pendingReminder: ReminderPlan?
    var reminderMessage: String?
    var reminderScheduled = false
    var exportMessage: String?
    /// Problems in the source file that no parser can repair, shown rather than swallowed
    /// (brief 10).
    var sourceWarnings: [String] = []
    /// What the parser actually recovered, so the user can judge the reading rather than take
    /// a generic caveat on trust.
    var sourceSummary: String?
    var indexedChunks = 0
    /// What is actually in the knowledge base, one row per document.
    ///
    /// The screen used to report only the batch just added - "Indexed 1 document. 73 passages
    /// available." - so after adding a resume, a portfolio indexed a minute earlier was nowhere
    /// on screen, and the user concluded it had failed. Its 57 passages were in the store.
    struct IndexedDocument: Identifiable {
        let id: String
        let filename: String
        let kind: String
        let passages: Int
    }
    var indexedDocuments: [IndexedDocument] = []
    var indexMessage: String?

    /// How the finished document will be produced, decided when the resume is loaded so the
    /// user knows before they spend time reviewing.
    enum ExportRoute {
        /// Substitute into the user's own template and compile it. Their layout, exactly.
        case ownTemplate
        /// Typeset through the built-in LaTeX template. Most people have no .tex file, and
        /// telling them their resume will look worse for it is not much of an answer.
        case builtInTemplate
        /// No LaTeX engine installed, so the document is drawn directly rather than failing.
        case nativeBecauseNoEngine
    }

    var exportRoute: ExportRoute = .builtInTemplate

    var exportRouteDescription: String {
        switch exportRoute {
        case .ownTemplate:
            "Export substitutes your approved lines into your own LaTeX template and compiles it, so the layout stays exactly as you designed it."
        case .builtInTemplate:
            "Export typesets your resume with LaTeX using a built-in template: justified text, dates on the right, and working links."
        case .nativeBecauseNoEngine:
            "No LaTeX engine was found, so export will draw the document directly. Install one with `brew install tectonic`, which needs no administrator password, for better typesetting."
        }
    }

    /// The document as it would be exported: every accepted and manually edited line applied,
    /// every rejected one left alone. Shown live so the user always sees the whole resume as it
    /// will be, not a pile of loose cards (brief 16.1).
    var previewDocument: ResumeDocument? {
        document?.applying(session.suggestions)
    }

    var reviewedCount: Int { session.reviewedCount }
    var totalCount: Int { session.suggestions.count }
    var canExport: Bool { session.canExport && !session.suggestions.isEmpty }

    func suggestion(forSlot slotID: String) -> Suggestion? {
        session.suggestions.first { $0.anchorRange.slotID == slotID }
    }

    /// A `.tex` file still says which words are a heading and which are a table cell. A PDF
    /// says only where the ink sat, so structure has to be inferred and whatever the original
    /// scrambled on the way out stays scrambled. Both are accepted, and the difference is
    /// reported rather than hidden.
    func loadTemplate(_ url: URL) {
        log.info("template: loading \(url.lastPathComponent, privacy: .public)")
        do {
            sourceWarnings = []
            latexTemplate = nil
            if url.pathExtension.lowercased() == "tex" {
                let source = try String(contentsOf: url, encoding: .utf8)
                document = LaTeXResumeParser().parse(source)
                latexTemplate = ResumeTemplate(
                    id: url.lastPathComponent, rawSource: source,
                    sourceDirectory: url.deletingLastPathComponent())
            } else {
                let text = try DocumentIngestor().extractText(from: url)
                // Links live in annotations rather than in the text stream, so they are read
                // separately and matched back onto the lines they cover.
                let result = PlainTextResumeParser().parse(
                    text, links: DocumentIngestor.extractLinks(from: url))
                document = result.document
                sourceWarnings = result.warnings

            }
            guard let document, !document.tailorableLines.isEmpty else {
                log.error("template: no tailorable lines")
                stage = .failed("No bullet lines were found in \(url.lastPathComponent), so there is nothing to tailor.")
                return
            }
            templateURL = url
            session = TailoringSession(suggestions: [])
            // A count of what was found beats a standing caveat: the user can see at a glance
            // whether the reading matches the document in front of them.
            let sections = document.sections.count
            let bullets = document.tailorableLines.count
            log.info("template: loaded, \(document.sections.count, privacy: .public) sections")
            let source = latexTemplate != nil ? "LaTeX source" : "extracted text"
            sourceSummary = "Read \(sections) section\(sections == 1 ? "" : "s") and \(bullets) editable line\(bullets == 1 ? "" : "s") from the \(source)."
            if PDFExporter.locateEngine() == nil {
                exportRoute = .nativeBecauseNoEngine
            } else {
                exportRoute = latexTemplate != nil ? .ownTemplate : .builtInTemplate
            }
            // Stays on the form: the requirements are still to come.
            stage = .setup
        } catch {
            log.error("template: failed: \(String(describing: error), privacy: .public)")
            stage = .failed("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Indexes the user's own documents into this app's storage.
    ///
    /// The app has to do this itself. It is sandboxed, so "Application Support" means a folder
    /// inside its own container, and an index built by the command line outside that container
    /// is invisible to it however identical the code path looks. More to the point, someone who
    /// installs the app has no command line tool at all.
    func indexDocuments(from selection: [URL]) async {
        stage = .working("Reading your documents…")
        log.info("index: start, \(selection.count, privacy: .public) file(s)")
        do {
            let embedder = try ContextualEmbedder()
            try await embedder.prepare()
            let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
            let report = try await KnowledgeIndexer(store: store, embedder: embedder)
                .ingest(files: selection)
            indexedChunks = try store.chunks().count
            refreshIndexCount()
            // The skipped files are listed in both cases. When nothing was read they are the
            // whole answer, and an earlier version replaced them with a generic sentence exactly then.
            var message = report.documents == 0
                ? "Nothing was indexed."
                : "Indexed \(report.documents) document\(report.documents == 1 ? "" : "s"). \(indexedChunks) passages available."
            if !report.skipped.isEmpty {
                // Brief 10: a file that could not be read is named, not dropped in silence.
                message += " Skipped " + report.skipped
                    .map { "\($0.filename) (\($0.reason))" }.joined(separator: "; ")
            } else if report.documents == 0 {
                message += " No files were in that selection."
            }
            log.info("index: skipped \(report.skipped.map(\.filename).joined(separator: ", "), privacy: .public)")
            indexMessage = message
            log.info("index: done, \(self.indexedChunks, privacy: .public) passages")
            stage = .setup
        } catch {
            log.error("index: failed: \(String(describing: error), privacy: .public)")
            stage = .failed(error.localizedDescription)
        }
    }

    /// Takes a document and its passages out of the evidence. Suggestions already drafted keep
    /// their citations until drafted again.
    func removeDocument(_ document: IndexedDocument) {
        do {
            try KnowledgeStore(url: KnowledgeStore.defaultURL()).removeDocument(id: document.id)
            indexMessage = "Removed \(document.filename)."
        } catch {
            indexMessage = "Could not remove \(document.filename): \(error.localizedDescription)"
        }
        passages = [:]
        pointChecks = []
        refreshIndexCount()
    }

    func refreshIndexCount() {
        guard let store = try? KnowledgeStore(url: KnowledgeStore.defaultURL()) else { return }
        // Before counting, so a document indexed on two devices is not listed twice. Cheap on a
        // store this size, and harmless when sync is off and there is nothing to merge.
        if let merged = try? store.mergeDuplicates(), merged > 0 {
            log.info("sync: merged \(merged, privacy: .public) duplicate rows")
        }
        // Documents indexed before the app group existed live in the old location. Bringing
        // them over beats showing an empty screen and letting the user conclude nothing worked.
        let moved = store.importLegacyStoreIfEmpty()
        if moved > 0 {
            indexMessage = "Brought \(moved) passages over from your earlier index."
        }
        indexedChunks = (try? store.chunks().count) ?? 0
        indexedDocuments = ((try? store.documents()) ?? [])
            .sorted { $0.addedAt < $1.addedAt }
            .map { IndexedDocument(id: $0.id, filename: $0.filename, kind: $0.kind.rawValue,
                                   passages: $0.chunks?.count ?? 0) }
    }

    /// Reads the posting, then fills the requirements box from what it found.
    ///
    /// Keeps the result in the posting history, so a posting read on the iPhone can be opened on
    /// the Mac. It is not tracked: that stays a separate press, so analysing a posting out of
    /// curiosity does not put it in the widget or on the list of things to apply to (brief 0.5).
    func analysePosting() async {
        let source = postingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        stage = .working("Reading the posting")
        postingMessage = nil
        isTracked = false

        postingWarnings = []
        log.info("analyse: start, \(source.count, privacy: .public) chars")
        do {
            let started = Date()
            let images = postingKind == "screenshot" ? postingImageURLs : []
            let result = try await JobExtractor().extract(from: source, images: images)
            log.info("analyse: done in \(Date().timeIntervalSince(started), format: .fixed(precision: 1))s")
            apply(result)
            // Kept so the share sheet can hand exactly this result to the app.
            lastResult = result
            rememberPosting(result)
            stage = .setup
        } catch {
            log.error("analyse: failed: \(String(describing: error), privacy: .public)")
            extraction = nil
            // .failed, not .setup. Returning to the form put the explanation at the bottom of a
            // scroll view that had just jumped back to the top, so a posting that failed in 11
            // seconds looked exactly like one still being read.
            stage = .failed((error as? LocalizedError)?.errorDescription
                ?? "Could not read the posting: \(error)")
        }
    }

    /// Shows an analysis, whether it was just run or handed over from the share sheet.
    func apply(_ result: JobExtractor.Result) {
        extraction = result.extraction
        // The requirements box stops being something to type by hand. It stays editable:
        // the extraction can be wrong, and the user is the one who can tell.
        let found = result.extraction.requiredSkills
            + result.extraction.preferredSkills
            + result.extraction.responsibilities
        // p15 points steer the rewrites, names are the fallback when the points stage was
        // refused. Held back until TailoringValidator could stop borrowed standing, leadership
        // and scale claims: Set C with posting sentences as requirements then measured zero
        // skill hallucinations, zero unsupported qualitative claims among offered rewrites, and
        // 76 suggestions offered against 98 for names - fewer, and aimed at what was asked.
        let points = result.extraction.requiredPoints + result.extraction.preferredPoints
        let lead = points.isEmpty
            ? result.extraction.requiredSkills + result.extraction.preferredSkills
            : points
        let forTailoring = lead + result.extraction.responsibilities
        if !forTailoring.isEmpty { requirements = forTailoring.joined(separator: "\n") }
        pointChecks = []
        postingMessage = Self.summary(of: result)
        postingWarnings = Self.warnings(of: result)
    }

    /// Loads a posting analysed in the share sheet, so the app does not analyse it a second time.
    func adopt(_ capture: SharedCapture, note: String = "Analysed from the share sheet.") {
        postingText = capture.postingText
        postingKind = capture.kind
        feedSource = nil
        apply(capture.result)
        lastResult = capture.result
        isTracked = capture.tracked
        let id = PostingCapture.identifier(forSource: capture.postingText.trimmingCharacters(in: .whitespacesAndNewlines))
        reminderScheduled = (try? PostingStore.snapshot(id: id, at: KnowledgeStore.defaultURL()))?.reminderID != nil
        reminderMessage = reminderScheduled ? "A reminder is already set for this posting." : nil
        postingMessage = [postingMessage, note].compactMap { $0 }.joined(separator: " ")
        refreshSavedPostings()
        stage = .setup
    }

    // MARK: - Posting history

    /// Every analysed posting on this device, and on the others once sync is on. Newest first.
    var savedPostings: [PostingSnapshot] = []
    /// The posting currently loaded, so the lists can mark it.
    var openPostingID: String? {
        let text = postingText.trimmingCharacters(in: .whitespacesAndNewlines)
        return extraction == nil || text.isEmpty ? nil : PostingCapture.identifier(forSource: text)
    }

    /// The last thing that stopped iCloud sync, in words the user can act on. nil when sync is
    /// off or nothing has gone wrong.
    var syncProblem: String?

    func refreshSavedPostings() {
        syncProblem = SyncSetting.isActiveForThisProcess ? SyncMonitor.problem() : nil
        let url = KnowledgeStore.defaultURL()
        if let store = try? KnowledgeStore(url: url), let merged = try? store.mergeDuplicates(), merged > 0 {
            log.info("sync: merged \(merged, privacy: .public) duplicate rows")
        }
        savedPostings = (try? PostingStore.history(at: url)) ?? []
    }

    /// Clears the posting and anything drafted for it. The documents and the resume stay.
    func newPosting() {
        postingText = ""
        postingKind = "paste"
        feedSource = nil
        extraction = nil
        lastResult = nil
        postingWarnings = []
        postingMessage = nil
        pointChecks = []
        pointProgress = nil
        isTracked = false
        reminderScheduled = false
        reminderMessage = nil
        requirements = ""
        session = TailoringSession(suggestions: [])
        exportMessage = nil
        stage = .setup
    }

    /// Loads a saved posting with its analysis, without reading it again. Suggestions drafted
    /// for the previous posting are cleared: they were aimed at it.
    func openSaved(_ posting: PostingSnapshot) {
        guard let capture = try? PostingStore.capture(id: posting.id, at: KnowledgeStore.defaultURL()) else {
            postingMessage = "This posting was saved before Jobell kept the analysis, so there is nothing to open. Paste or share it again."
            return
        }
        pointChecks = []
        pointProgress = nil
        postingMessage = nil
        session = TailoringSession(suggestions: [])
        exportMessage = nil
        let from = posting.capturedOn.isEmpty ? "" : " on your \(posting.capturedOn)"
        adopt(capture, note: "Opened from your postings, analysed\(from) \(posting.capturedAt.formatted(date: .abbreviated, time: .shortened)).")
    }

    func deleteSaved(_ posting: PostingSnapshot) {
        do {
            try PostingStore.delete(id: posting.id, at: KnowledgeStore.defaultURL())
            if openPostingID == posting.id { isTracked = false }
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            postingMessage = "Could not remove the posting: \(error.localizedDescription)"
        }
        refreshSavedPostings()
    }

    // MARK: - AirDrop

    /// The posting ready to send, or nil when it has no stored analysis to send.
    func postingFile(id: String?) -> PostingFile? {
        guard let id, let transfer = try? PostingTransfer.make(id: id, at: KnowledgeStore.defaultURL()) else { return nil }
        return PostingFile(transfer: transfer)
    }

    /// Adds a posting received as a `.jobell` file and returns it, for the caller to open. The
    /// caller decides, because opening it while suggestions are under review would discard them.
    func receivePosting(at url: URL) -> PostingSnapshot? {
        do {
            let transfer = try PostingTransfer.decode(Data(contentsOf: url))
            let id = try transfer.save(at: KnowledgeStore.defaultURL())
            log.info("airdrop: received \(url.lastPathComponent, privacy: .public)")
            WidgetCenter.shared.reloadAllTimelines()
            refreshSavedPostings()
            return savedPostings.first { $0.id == id }
        } catch {
            postingMessage = "Could not open \(url.lastPathComponent): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            return nil
        }
    }

    func markApplied(_ posting: PostingSnapshot) {
        do {
            try PostingStore.markApplied(id: posting.id, at: KnowledgeStore.defaultURL())
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            postingMessage = "Could not mark it applied: \(error.localizedDescription)"
        }
        refreshSavedPostings()
    }

    /// Saves the analysis untracked. Tracking already given to this posting is kept.
    private func rememberPosting(_ result: JobExtractor.Result) {
        let text = postingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = PostingCapture.record(
            from: result.extraction, source: text, sourceKind: postingKind,
            refusedStages: result.refusedStages)
        let url = KnowledgeStore.defaultURL()
        do {
            try PostingStore.remember(record, at: url)
            isTracked = (try PostingStore.snapshot(id: record.id, at: url))?.isTracked ?? false
        } catch {
            log.error("history: could not save: \(String(describing: error), privacy: .public)")
        }
        refreshSavedPostings()
    }

    /// Names what was found and, just as plainly, what was not.
    ///
    /// The absences are the point: a missing deadline is why no reminder can be scheduled, and
    /// saying so here is cheaper than the user wondering later (brief 13).
    private static func summary(of result: JobExtractor.Result) -> String {
        let extraction = result.extraction
        let found = extraction.requiredSkills.count + extraction.preferredSkills.count
            + extraction.responsibilities.count
        var parts = ["Read \(found) requirement\(found == 1 ? "" : "s")."]

        if extraction.company?.isEmpty ?? true { parts.append("No company name stated.") }
        if extraction.applyDeadline == nil {
            parts.append("No deadline stated, so none is stored and none can be reminded about.")
        }
        return parts.joined(separator: " ")
    }

    private static func warnings(of result: JobExtractor.Result) -> [String] {
        var warnings: [String] = []
        // First, because it decides whether the rest is worth reading. Seen on a RemoteOK page
        // the app analysed and tailored a resume for, while it said "Please do not apply."
        if let closed = result.extraction.closedNotice {
            warnings.append("The page says this posting is closed: \u{201C}\(closed)\u{201D} Check the listing before spending time on it.")
        }
        let omitted = result.extraction.omittedLines
        if !omitted.isEmpty {
            let language = result.extraction.omittedLanguage ?? "a language the on-device model does not read"
            let sample = omitted.prefix(3).map { "\u{201C}\($0.prefix(70))\u{201D}" }.joined(separator: ", ")
            warnings.append("The model would not read this posting with its \(language) lines in, so \(omitted.count) line\(omitted.count == 1 ? " was" : "s were") left out: \(sample)\(omitted.count > 3 ? ", …" : ""). If a requirement was among them, it was not analysed.")
        }
        if result.refusedStages.contains("eligibility") {
            warnings.append("The work-authorisation wording in this posting was never read: the on-device safety system refused that stage. Nothing was assumed in its place, so read the posting's own words on visas and location before you apply.")
        }
        for stage in result.refusedStages where stage != "eligibility" {
            warnings.append("The \(stage) stage was refused by the on-device safety system, so those fields are missing rather than empty.")
        }
        // Shown, not swallowed. The user is the one who can tell an invented requirement from a
        // badly read posting, and they cannot if the drop is silent.
        let dropped = result.extraction.droppedRequirements
        if !dropped.isEmpty {
            warnings.append("Dropped \(dropped.count) requirement\(dropped.count == 1 ? "" : "s") the posting does not contain: \(dropped.joined(separator: ", ")).")
        }
        return warnings
    }

    /// Checks each requirement point against the indexed documents.
    ///
    /// A point naming technologies is checked name by name, so "React, TypeScript, Go" can come
    /// back as two shown and one not. A point naming only a vocabulary concept is checked as a
    /// whole. A point naming nothing code can match is returned as the user's to judge with the
    /// passages found for it, and never as a gap.
    func checkPoints() async {
        guard let extraction else { return }
        let names = extraction.requiredSkills + extraction.preferredSkills
        var points = RequirementPoint.link(extraction.requiredPoints, names: names, preferred: false)
            + RequirementPoint.link(extraction.preferredPoints, names: names, preferred: true)
        // Names that sit in no point still came from the posting, and are checked. They share one
        // card: given a card each, a duty such as "Develop solutions using RAG, MCP, Memory" put
        // "Memory" on screen as though it were a requirement of its own.
        let covered = Set(points.flatMap(\.named))
        let leftover = names.filter { !covered.contains($0) }
        if !leftover.isEmpty {
            points.append(RequirementPoint(
                text: "Also named in the posting", named: leftover, isPreferred: false, isCheckable: true))
        }

        pointChecks = []
        if let unavailable = ModelReadiness.explanation() {
            pointProgress = unavailable
            return
        }
        log.info("points: checking \(points.count, privacy: .public)")
        do {
            let embedder = try ContextualEmbedder()
            try await embedder.prepare()
            let candidates = try KnowledgeStore(url: KnowledgeStore.defaultURL()).candidates()
            guard !candidates.isEmpty else {
                pointProgress = "Add your documents first. Every check has to point at a passage in them."
                return
            }
            passages = Dictionary(candidates.map { ($0.chunkID, $0.text) }, uniquingKeysWith: { a, _ in a })
            let matcher = SkillMatcher(embedder: embedder)

            for (index, point) in points.enumerated() {
                pointProgress = "Checking \(index + 1) of \(points.count)…"
                let subjects = point.named.isEmpty ? [point.text] : point.named
                var results: [SkillResult] = []
                for subject in subjects {
                    results.append(try await matcher.judge(skill: subject, named: point.named.isEmpty ? [] : [subject], against: candidates))
                }
                pointChecks.append(PointCheck(point: point, results: results))
            }
            pointProgress = nil
            log.info("points: done")
        } catch {
            log.error("points: failed: \(String(describing: error), privacy: .public)")
            pointProgress = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Works out what the reminder would be, without creating it.
    ///
    /// The confirmation is not a formality: the reminder lands in the user's own Reminders app,
    /// which this app does not own and cannot tidy up for them (brief 0.5).
    func prepareReminder() {
        guard let extraction, isTracked else { return }
        reminderMessage = nil
        do {
            pendingReminder = try ReminderPlanner.plan(
                title: extraction.title ?? "this role",
                company: extraction.company ?? "",
                deadline: extraction.applyDeadline,
                applyURL: extraction.applyURL,
                lead: reminderLead,
                manualDate: reminderLead == .manual ? reminderManualDate : nil)
        } catch {
            pendingReminder = nil
            reminderMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// Writes the confirmed reminder, and only then.
    func confirmReminder() async {
        guard let plan = pendingReminder, let extraction else { return }
        let postingID = PostingCapture.identifier(
            forSource: postingText.trimmingCharacters(in: .whitespacesAndNewlines))
        pendingReminder = nil
        log.info("reminder: scheduling for \(postingID, privacy: .public)")

        do {
            let url = KnowledgeStore.defaultURL()
            let existing = try PostingStore.snapshot(id: postingID, at: url)?.reminderID
            let identifier = try await ReminderService().schedule(plan, replacing: existing)
            try PostingStore.setReminder(identifier, forPostingID: postingID, at: url)
            reminderScheduled = true
            reminderMessage = "Reminder set for \(Self.readable(plan.due)) in your Reminders app."
            log.info("reminder: scheduled")
        } catch {
            log.error("reminder: failed: \(String(describing: error), privacy: .public)")
            reminderMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
        _ = extraction
    }

    /// What the posting says about work permits and location, in plain words.
    ///
    /// Facts, not a verdict. The user decided on 2026-09-13 that nothing is hidden on the
    /// strength of this reading, and set A measured why: it was right for 13 of 40 postings. So
    /// this names what was read and the quotes carry the weight.
    var eligibilitySummary: String? {
        guard let extraction, !postingWarnings.contains(where: { $0.contains("work-authorisation wording") }) else {
            return nil
        }
        let place = extraction.regionLabel ?? extraction.country
        switch extraction.eligibility {
        case .needsWorkAuthorization:
            return "Asks for an existing right to work\(place.map { " in \($0)" } ?? " in a named country"), such as citizenship or a work permit."
        case .regionLocked:
            return "Hires only from \(place ?? "a named region or country")."
        case .worldwideWithConstraints:
            return "Hires beyond one country, with a condition attached, such as visa sponsorship or a timezone."
        case .openWorldwide:
            return "Says it hires in any country."
        case .unclear:
            return "Does not say whether a work permit is needed or where it can hire from."
        }
    }

    static func readable(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Saves the posting so the widget can show it. Reversible, and the user asked for it.
    func trackPosting() {
        guard let extraction else { return }
        let record = PostingCapture.record(
            from: extraction,
            source: postingText.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceKind: postingKind,
            refusedStages: lastResult?.refusedStages ?? [])
        do {
            try PostingStore.track(record, at: KnowledgeStore.defaultURL())
            isTracked = true
            reminderScheduled = false
            reminderMessage = nil
            postingMessage = "Tracking this posting. It is now in the widget."
            // The widget otherwise waits for its hourly refresh, so a posting tracked on the
            // iPhone was missing from the home screen long after Track was pressed.
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            postingMessage = "Could not save the posting: \(error.localizedDescription)"
        }
        refreshSavedPostings()
    }

    /// Reads a posting out of screenshots, using the same OCR path the eval set measures.
    func readPosting(fromScreenshots urls: [URL]) async {
        stage = .working("Reading the screenshots")
        do {
            postingImageURLs = urls
            postingText = try await ScreenshotOCR.recognizeText(at: urls)
            postingKind = "screenshot"
            postingMessage = "Read \(urls.count) image\(urls.count == 1 ? "" : "s"). Check the text before analysing."
        } catch {
            postingMessage = "Could not read the screenshots: \(error.localizedDescription)"
        }
        stage = .setup
    }

    func generateSuggestions() async {
        guard let document else { return }
        // Checked before starting. Tailoring calls the model directly, and an unready model failed
        // part-way with an error that named nothing the user could do.
        if let unavailable = ModelReadiness.explanation() {
            stage = .failed(unavailable)
            return
        }
        let lines = document.tailorableLines
        guard !lines.isEmpty else {
            stage = .failed("No bullet lines were found in that resume, so there is nothing to tailor.")
            return
        }
        stage = .working("Drafting suggestions from your documents…")
        do {
            let embedder = try ContextualEmbedder()
            try await embedder.prepare()
            let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
            let candidates = try store.candidates()
            guard !candidates.isEmpty else {
                stage = .failed("No documents have been added yet. Every suggestion has to cite evidence from your own resume, projects or transcripts, so add those first.")
                return
            }
            let outcome = try await ResumeTailor(embedder: embedder).suggest(
                lines: lines,
                requirements: requirements.split(separator: "\n").map(String.init),
                against: candidates
            )
            session = outcome.session
            // The only transition into review, and only once there is something to review.
            stage = .reviewing
        } catch {
            // Brief 10: say what went wrong rather than showing an empty list that looks like
            // "no suggestions".
            stage = .failed(error.localizedDescription)
        }
    }

    func decide(_ suggestionID: String, _ status: SuggestionStatus, manualText: String? = nil) {
        guard let index = session.suggestions.firstIndex(where: { $0.id == suggestionID }) else { return }
        session.suggestions[index].apply(status, manualText: manualText)
    }

    var isExporting = false
    var exportFailed = false

    /// Builds the PDF off the main thread, since a LaTeX compile takes seconds and the window
    /// froze while it ran. Returns the file written, so the caller can show it.
    func exportPDF(to url: URL) async -> URL? {
        guard let previewDocument else { return nil }
        isExporting = true
        exportMessage = "Typesetting your resume…"
        exportFailed = false
        defer { isExporting = false }
        let route = exportRoute
        let template = latexTemplate
        let session = session
        do {
            let written = try await Task.detached { () throws -> URL in
                // Only reviewed suggestions reach a template, and a rejected one carries the
                // original line, so nothing unapproved can be substituted in.
                switch route {
                case .ownTemplate:
                    if let template {
                        return try PDFExporter().export(template: template, session: session, to: url)
                    }
                case .builtInTemplate:
                    let builtIn = ResumeTemplate(
                        id: "builtin", rawSource: BuiltInLaTeXTemplate.document(from: previewDocument))
                    // The document already carries the approved text, so the session passed here
                    // is empty: substituting again would be a second, unnecessary chance to put a
                    // line in the wrong place.
                    return try PDFExporter().export(
                        template: builtIn, session: TailoringSession(suggestions: []), to: url)
                case .nativeBecauseNoEngine:
                    break
                }
                try ResumePDFRenderer(maxPages: 2).render(previewDocument).write(to: url)
                return url
            }.value
            exportMessage = route == .ownTemplate
                ? "Saved \(written.lastPathComponent) from your LaTeX template."
                : "Saved \(written.lastPathComponent)."
            return written
        } catch {
            // Brief 16.3: a failed compile says what went wrong rather than leaving a broken
            // or missing file with no explanation.
            exportMessage = error.localizedDescription
            exportFailed = true
            return nil
        }
    }
}
