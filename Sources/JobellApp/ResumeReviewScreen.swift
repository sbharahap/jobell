import CoreData
import SwiftUI
import UniformTypeIdentifiers
import JobellKit

/// The Mac window: saved postings down the left, and on the right either the setup steps or the
/// review screen from brief 16.1 and 19 - the whole resume in the middle, suggestions as cards
/// down the right in the order they appear in the document.
///
/// Showing the full document rather than a stack of loose sentence cards is the point. The user
/// is deciding what their resume will say, and that judgement needs the surrounding text.
struct ResumeReviewScreen: View {
    @State private var model = ReviewModel()
    @State private var editing: String?
    @State private var editText = ""
    /// A posting the user picked while suggestions for another were under review.
    @State private var pendingOpen: PostingSnapshot?

    var body: some View {
        NavigationSplitView {
            PostingsSidebar(model: model, open: open)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            Group {
                switch model.stage {
                case .setup:
                    SetupPage(model: model)
                case .working(let message):
                    WorkingPanel(message: message)
                        .background(Theme.canvas)
                case .failed(let message):
                    FailurePanel(message: message) { model.stage = .setup }
                        .background(Theme.canvas)
                case .reviewing:
                    reviewLayout
                }
            }
            .navigationTitle(isReviewing ? "Review suggestions" : "Tailor resume")
            .toolbar { toolbar }
        }
        .frame(minWidth: 1000, minHeight: 640)
        .task {
            model.refreshSavedPostings()
            receiveFromDownloads()
        }
        // Postings from the iPhone arrive while the window is open, through sync.
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
            model.refreshSavedPostings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshSavedPostings()
            receiveFromDownloads()
        }
        // A .jobell file opened from Finder or from the AirDrop notification.
        .onOpenURL { url in
            guard url.isFileURL, let posting = model.receivePosting(at: url) else { return }
            AirDropInbox.markSeen(url)
            open(posting)
        }
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .alert("Open another posting?", isPresented: .constant(pendingOpen != nil)) {
            Button("Keep reviewing", role: .cancel) { pendingOpen = nil }
            Button("Open") {
                if let posting = pendingOpen { model.openSaved(posting) }
                pendingOpen = nil
            }
        } message: {
            Text("The suggestions you are reviewing were drafted for the current posting, and your decisions on them are not kept.")
        }
    }

    /// AirDrop puts what the iPhone sends in Downloads. Each new .jobell file there is added once;
    /// the newest is opened.
    private func receiveFromDownloads() {
        let received = AirDropInbox.newFiles().compactMap { url -> PostingSnapshot? in
            defer { AirDropInbox.markSeen(url) }
            return model.receivePosting(at: url)
        }
        if let latest = received.last { open(latest) }
    }

    private var isReviewing: Bool {
        if case .reviewing = model.stage { return true } else { return false }
    }

    private func open(_ posting: PostingSnapshot) {
        if isReviewing, model.totalCount > 0 {
            pendingOpen = posting
        } else {
            model.openSaved(posting)
        }
    }

    private var reviewLayout: some View {
        HSplitView {
            DocumentPane(model: model, editing: $editing)
                .frame(minWidth: 460)
            AnnotationPane(model: model, editing: $editing, editText: $editText)
                .frame(minWidth: 300, idealWidth: 360, maxWidth: 460)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if isReviewing {
                Button {
                    model.stage = .setup
                } label: {
                    Label("Back to setup", systemImage: "chevron.left")
                }
            } else if model.totalCount > 0, case .setup = model.stage {
                Button {
                    model.stage = .reviewing
                } label: {
                    Label("Back to suggestions", systemImage: "chevron.right")
                }
            }
        }
        ToolbarItem(placement: .status) {
            if model.totalCount > 0 {
                Text("\(model.reviewedCount) of \(model.totalCount) reviewed")
                    .foregroundStyle(model.canExport ? Color.green : .secondary)
                    .monospacedDigit()
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                export()
            } label: {
                Label("Export PDF", systemImage: "square.and.arrow.down")
            }
            // Brief 16.2: locked until every suggestion has been decided. Disabled rather than
            // hidden, so the reason for the lock is visible.
            .disabled(!model.canExport || model.isExporting)
            .help(model.canExport
                  ? "Save the tailored resume"
                  : "\(model.totalCount - model.reviewedCount) suggestions still need a decision")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "resume-tailored.pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            // Shown in Finder, so the file is found at once rather than looked for.
            if let written = await model.exportPDF(to: url) {
                NSWorkspace.shared.activateFileViewerSelecting([written])
            }
        }
    }
}

// MARK: - Postings

/// Every analysed posting, from this Mac and, with sync on, from the iPhone.
private struct PostingsSidebar: View {
    @Bindable var model: ReviewModel
    let open: (PostingSnapshot) -> Void
    @State private var pendingDelete: PostingSnapshot?

    private var toApply: [PostingSnapshot] { model.savedPostings.filter { $0.isTracked && $0.appliedAt == nil } }
    private var analysed: [PostingSnapshot] { model.savedPostings.filter { !$0.isTracked && $0.appliedAt == nil } }
    private var applied: [PostingSnapshot] { model.savedPostings.filter { $0.appliedAt != nil } }

    var body: some View {
        List(selection: Binding(
            get: { model.openPostingID },
            set: { id in
                if let posting = model.savedPostings.first(where: { $0.id == id }) { open(posting) }
            })
        ) {
            Button {
                model.newPosting()
            } label: {
                Label("New posting", systemImage: "square.and.pencil")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.brand)
            .padding(.vertical, 2)

            if model.savedPostings.isEmpty {
                Text("Postings you analyse, here or on your iPhone, are kept here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            section("To apply", toApply)
            section("Analysed", analysed)
            section("Applied", applied)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { syncNote }
        .confirmationDialog(
            "Remove \(pendingDelete.map(name) ?? "this posting") from your postings?",
            isPresented: .constant(pendingDelete != nil)
        ) {
            Button("Remove", role: .destructive) {
                if let posting = pendingDelete { model.deleteSaved(posting) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("A reminder already in your Reminders app stays there. With iCloud sync on, the posting is removed from your other devices too.")
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ postings: [PostingSnapshot]) -> some View {
        if !postings.isEmpty {
            Section(title) {
                ForEach(postings) { posting in
                    PostingRow(posting: posting)
                        .tag(posting.id)
                        .contextMenu {
                            if posting.isTracked, posting.appliedAt == nil {
                                Button("Mark as applied") { model.markApplied(posting) }
                            }
                            Button("Remove from postings", role: .destructive) { pendingDelete = posting }
                        }
                }
            }
        }
    }

    private func name(_ posting: PostingSnapshot) -> String {
        posting.company.isEmpty ? (posting.title.isEmpty ? "this posting" : posting.title) : posting.company
    }

    /// Says how iPhone postings get here, because nothing else on screen would.
    private var syncNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if SyncSetting.isRequested() {
                    Image(systemName: "icloud.fill")
                        .foregroundStyle(Theme.brand)
                    Text("Postings tracked on your iPhone sync here automatically with iCloud. You can also send via AirDrop.")
                } else {
                    Image(systemName: "iphone.and.arrow.forward")
                        .foregroundStyle(Theme.brand)
                    Text("From your iPhone: tap Send in step 4 of a posting and choose this Mac under AirDrop. It appears here by itself.")
                }
            }
            if let problem = model.syncProblem {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
                    Text(problem).foregroundStyle(.orange)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        // No fixedSize here. The inset is measured at a near-zero width at some point, and a
        // fixed height taken from that measurement - one character per line, 3,500 points tall -
        // became the window's minimum: the sidebar and the page were laid out far off screen and
        // the sidebar looked empty.
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}

private struct PostingRow: View {
    let posting: PostingSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: posting.capturedOn == "iPhone" ? "iphone" : "laptopcomputer")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14)
                .padding(.top, 3)
                .help(posting.capturedOn.isEmpty ? "" : "Analysed on your \(posting.capturedOn)")
            VStack(alignment: .leading, spacing: 1) {
                Text(posting.company.isEmpty ? (posting.title.isEmpty ? "Untitled posting" : posting.title) : posting.company)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if !posting.company.isEmpty, !posting.title.isEmpty {
                    Text(posting.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                detail
            }
        }
        .padding(.vertical, 2)
        .opacity(posting.canOpen ? 1 : 0.55)
    }

    @ViewBuilder
    private var detail: some View {
        if let applied = posting.appliedAt {
            Text("Applied \(applied.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2).foregroundStyle(.green)
        } else if let deadline = posting.deadline {
            Text("Closes \(deadline.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2)
                .foregroundStyle(deadline < Date().addingTimeInterval(86_400 * 2) ? .orange : .secondary)
        } else {
            Text(posting.capturedAt.formatted(date: .abbreviated, time: .omitted))
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Setup

private struct SetupPage: View {
    @Bindable var model: ReviewModel
    @State private var urlInput = ""
    /// Set while the user is being asked to approve one fetch, to one host. Cleared either way,
    /// so approval never carries over to the next address (brief 0.4).
    @State private var pendingHost: String?
    @State private var pendingURL: String?
    @State private var browsingFeeds = false
    @State private var pendingRemoval: ReviewModel.IndexedDocument?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                documentsStep
                resumeStep
                postingStep
                requirementsStep
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .task { model.refreshIndexCount() }
        .sheet(isPresented: $browsingFeeds) {
            FeedListView(model: model) { browsingFeeds = false }
                .frame(minWidth: 560, minHeight: 520)
        }
        // Nothing reaches the Reminders app until this is answered. The alert states the exact
        // title, the exact time, and where it will appear, because a reminder the user did not
        // expect is one they have to go and delete themselves (brief 0.5).
        .alert("Add this reminder?", isPresented: .constant(model.pendingReminder != nil)) {
            Button("Cancel", role: .cancel) { model.pendingReminder = nil }
            Button("Add reminder") { Task { await model.confirmReminder() } }
        } message: {
            if let plan = model.pendingReminder {
                Text("\"\(plan.title)\" will be added to your Reminders app, due \(ReviewModel.readable(plan.due)).\n\n\(plan.deadline == nil ? "The posting states no closing date, so this is the date you chose." : "Counted back from the closing date the posting states.")")
            }
        }
        // Named per fetch, and dismissed either way, so agreeing once does not agree to the next
        // address (brief 0.4).
        .alert("Fetch this posting?", isPresented: .constant(pendingHost != nil)) {
            Button("Cancel", role: .cancel) { pendingHost = nil; pendingURL = nil }
            Button("Fetch") {
                let target = pendingURL
                pendingHost = nil
                pendingURL = nil
                if let target { Task { await fetchPosting(target) } }
            }
        } message: {
            Text("This sends one request to \(pendingHost ?? "") to read the posting. Nothing from your own documents is sent, now or ever.")
        }
        .confirmationDialog(
            "Remove \(pendingRemoval?.filename ?? "this document") from your documents?",
            isPresented: .constant(pendingRemoval != nil)
        ) {
            Button("Remove", role: .destructive) {
                if let document = pendingRemoval { model.removeDocument(document) }
                pendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("Its passages stop counting as evidence. The file itself is not touched. With iCloud sync on, it is removed from your other devices too.")
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tailor your resume")
                .font(.system(size: 30, weight: .bold))
            Text("Your resume file is never changed. Suggestions wait here until you accept or edit them, and the finished document is only built when you export.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                StepChip(label: "Documents", done: model.indexedChunks > 0)
                StepChip(label: "Resume", done: model.document != nil)
                StepChip(label: "Posting", done: model.extraction != nil)
                StepChip(label: "Suggestions", done: model.totalCount > 0)
            }
            .padding(.top, 2)
        }
        .padding(.bottom, 4)
    }

    // MARK: 1. Documents

    private var documentsStep: some View {
        StepCard(
            number: 1, title: "Your documents",
            subtitle: "Resume, portfolio, project write-ups, transcripts. Every suggestion may only use facts these contain.",
            done: model.indexedChunks > 0
        ) {
            HStack(spacing: 12) {
                Button { chooseDocuments() } label: {
                    Label("Add documents…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                if model.indexedChunks > 0 {
                    Label("\(model.indexedChunks) passages ready", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.green)
                }
            }
            Text("PDF, Word, rich text, Markdown or images, several at a time. Slides need exporting to PDF first.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = model.indexMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.indexedDocuments.isEmpty {
                VStack(spacing: 8) {
                    ForEach(model.indexedDocuments) { document in
                        FileRow(
                            symbol: document.kind == "resume" ? "person.text.rectangle" : "doc.text",
                            name: document.filename,
                            detail: "\(document.kind.capitalized) · \(document.passages) passages"
                        ) {
                            Button {
                                pendingRemoval = document
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Remove from your documents")
                        }
                    }
                }
            }
        }
    }

    // MARK: 2. Resume

    private var resumeStep: some View {
        StepCard(
            number: 2, title: "The resume to tailor",
            subtitle: "PDF, LaTeX, Markdown or plain text. A .tex file keeps your own layout exactly; anything else is typeset with a built-in template.",
            done: model.document != nil
        ) {
            if let url = model.templateURL, model.document != nil {
                FileRow(symbol: "doc.richtext", name: url.lastPathComponent, detail: model.sourceSummary ?? "") {
                    Button("Change…") { chooseTemplate() }
                }
                Label(model.exportRouteDescription, systemImage: "square.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(model.exportRoute == .nativeBecauseNoEngine ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button { chooseTemplate() } label: {
                    Label("Choose resume file…", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.borderedProminent)
            }
            if !model.sourceWarnings.isEmpty {
                Callout(symbol: "exclamationmark.triangle.fill", tint: .orange) {
                    ForEach(model.sourceWarnings, id: \.self) { warning in
                        Text(warning).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: 3. Posting

    private var postingStep: some View {
        StepCard(
            number: 3, title: "The job posting",
            subtitle: "Paste it, read it from screenshots, fetch it from its address, or open one from the list on the left.",
            done: model.extraction != nil
        ) {
            HStack(spacing: 8) {
                Button { browsingFeeds = true } label: {
                    Label("Find new postings…", systemImage: "magnifyingglass")
                }
                Button { chooseScreenshots() } label: {
                    Label("Screenshots…", systemImage: "photo.on.rectangle")
                }
                TextField("https://…", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { askBeforeFetching() }
                Button("Fetch") { askBeforeFetching() }
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let source = model.feedSource, model.postingKind.hasPrefix("feed:") {
                Link("From \(source.source.name): view the listing", destination: source.url).font(.caption)
            }

            Editor(text: $model.postingText, placeholder: "Paste the job posting here", height: 170)

            HStack(spacing: 12) {
                Button {
                    Task { await model.analysePosting() }
                } label: {
                    Label("Analyse posting", systemImage: "text.magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.postingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let message = model.postingMessage {
                    Text(message)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let extraction = model.extraction {
                Divider().padding(.vertical, 4)
                analysis(extraction)
            }
        }
    }

    @ViewBuilder
    private func analysis(_ extraction: JobExtraction) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(extraction.title ?? "Untitled role")
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let company = extraction.company, !company.isEmpty {
                    Text(company).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Tag(symbol: "calendar", text: extraction.applyDeadline.map { "Closes \($0)" } ?? "No deadline stated",
                        tint: extraction.applyDeadline == nil ? .secondary : .orange)
                    if model.isTracked { Tag(symbol: "checkmark", text: "Tracked", tint: .green) }
                }
                .padding(.top, 2)
            }
            Spacer()
            Button {
                model.trackPosting()
            } label: {
                Label(model.isTracked ? "Tracked" : "Track this posting",
                      systemImage: model.isTracked ? "checkmark.circle.fill" : "pin")
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isTracked ? .green : Theme.brand)
            .disabled(model.isTracked)
            .help("Adds it to the widget, so you can be reminded and tick it off once applied.")
        }

        if !model.postingWarnings.isEmpty {
            Callout(symbol: "exclamationmark.triangle.fill", tint: .orange) {
                ForEach(model.postingWarnings, id: \.self) { warning in
                    Text(warning).fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        if let summary = model.eligibilitySummary {
            Callout(symbol: "globe", tint: Theme.brand) {
                Text("Work permit and location").font(.callout.weight(.semibold))
                Text(summary).fixedSize(horizontal: false, vertical: true)
                // No quotes under an unclear reading: they support nothing. Seen on a whole
                // RemoteOK page, where "Log in" and "$10k - $20k" were listed as work-permit
                // evidence under "Does not say whether a work permit is needed".
                ForEach(extraction.eligibility == .unclear ? [] : extraction.eligibilitySignals, id: \.self) { quote in
                    Text("\u{201C}\(quote)\u{201D}")
                        .font(.caption).italic()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Said every time, because the reading is wrong often enough that the quotes, not
                // the sentence above, are what to go by.
                Text("This reading is often wrong, so go by the quoted lines. Nothing is hidden or skipped because of it; whether to apply is your call.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        if model.isTracked { reminder }

        if !(extraction.requiredPoints.isEmpty && extraction.requiredSkills.isEmpty) {
            PointChecksView(model: model)
        }
    }

    private var reminder: some View {
        Callout(symbol: "bell", tint: Theme.brand) {
            Text("Remind me to apply").font(.callout.weight(.semibold))
            Text("Adds one reminder to your Reminders app. Jobell never reads what is already there, and never picks a date the posting does not state. With no closing date, choose one yourself.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $model.reminderLead) {
                ForEach(ReminderPlanner.Lead.allCases, id: \.self) { lead in
                    Text(lead.label).tag(lead)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if model.reminderLead == .manual {
                DatePicker("Remind me on", selection: $model.reminderManualDate, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .frame(maxWidth: 260)
            }
            HStack(spacing: 10) {
                Button(model.reminderScheduled ? "Reminder set" : "Set reminder") {
                    model.prepareReminder()
                }
                .disabled(model.reminderScheduled)
                if let message = model.reminderMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(model.reminderScheduled ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: 4. Requirements

    private var requirementsStep: some View {
        StepCard(
            number: 4, title: "What the posting asks for",
            subtitle: "Filled in by the analysis, and yours to correct. These decide what each rewrite leads with; nothing here is ever claimed on your behalf.",
            done: model.totalCount > 0
        ) {
            Editor(text: $model.requirements, placeholder: "One requirement per line", height: 140)
            HStack(spacing: 12) {
                Button {
                    Task { await model.generateSuggestions() }
                } label: {
                    Label("Draft suggestions", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.document == nil
                          || model.requirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if model.document == nil {
                    Text("Choose the resume to tailor in step 2 first.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Actions

    private func askBeforeFetching() {
        let text = urlInput.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        do {
            pendingHost = try PostingFetcher.host(of: text)
            pendingURL = text
        } catch {
            model.postingMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func fetchPosting(_ text: String) async {
        do {
            model.postingText = try await PostingFetcher.fetch(text)
            model.postingKind = "url"
            model.postingMessage = "Fetched. Check the text before analysing."
        } catch {
            model.postingMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func chooseScreenshots() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg, .image]
        panel.prompt = "Read"
        panel.message = "Choose the screenshots of the posting. Several at once is fine; they are read in the order you pick them."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task { await model.readPosting(fromScreenshots: panel.urls) }
    }

    private func chooseDocuments() {
        let panel = NSOpenPanel()
        // Files and folders both, and several at once: someone gathering their evidence thinks
        // in documents, not in directories.
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // Every format the reader handles, plus slides and Pages files it cannot. Those are
        // accepted so the report can say "export it as a PDF"; greyed out, they gave no reason,
        // which is how a portfolio could not be added and nobody could tell why.
        let extensions = DocumentIngestor.supportedExtensions.union(DocumentIngestor.exportFirstExtensions)
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) } + [.folder]
        panel.prompt = "Add"
        panel.message = "Choose your resume, portfolio, project write-ups and transcripts. Pick several at once, or a whole folder."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        Task { await model.indexDocuments(from: panel.urls) }
    }

    private func chooseTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "tex") ?? .plainText,
            .pdf, .plainText,
            UTType(filenameExtension: "md") ?? .plainText,
        ]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // No stage override here: loadTemplate decides, so a failure is not overwritten by a
        // caller that assumes it worked.
        model.loadTemplate(url)
    }
}

// MARK: - Pieces

/// One numbered step as a white card on the grey page, the number turning into a green tick once
/// the step is done, so the page reads as progress at a glance.
private struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let subtitle: String
    let done: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(done ? Color.green : Theme.brand)
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                    } else {
                        Text("\(number)").font(.system(size: 13, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(subtitle)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.leading, 38)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.black.opacity(0.06)) }
        .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
    }
}

private struct StepChip: View {
    let label: String
    let done: Bool

    var body: some View {
        Label(label, systemImage: done ? "checkmark.circle.fill" : "circle")
            .font(.caption.weight(.semibold))
            .foregroundStyle(done ? Color.green : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(done ? Color.green.opacity(0.12) : Color.black.opacity(0.05), in: .capsule)
    }
}

private struct FileRow<Trailing: View>: View {
    let symbol: String
    let name: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(Theme.brand)
                .frame(width: 34, height: 34)
                .background(Theme.brand.opacity(0.10), in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(10)
        .background(Theme.canvas, in: .rect(cornerRadius: 10))
    }
}

private struct Callout<Content: View>: View {
    let symbol: String
    let tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) { content }
                .font(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: .rect(cornerRadius: 10))
    }
}

private struct Tag: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: .capsule)
    }
}

/// A text box that looks like part of the card rather than a bordered field, with a placeholder
/// so an empty box says what goes in it.
private struct Editor: View {
    @Binding var text: String
    let placeholder: String
    let height: CGFloat

    var body: some View {
        TextEditor(text: $text)
            .font(.callout)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: height)
            .background(Theme.canvas, in: .rect(cornerRadius: 10))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.callout).foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 13)
                        .allowsHitTesting(false)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.black.opacity(0.06)) }
    }
}

/// The `.jobell` files AirDrop has left in Downloads that have not been taken in yet.
///
/// A file is remembered by name and modification time rather than deleted: it is the user's
/// Downloads folder, and a posting removed from the list later must not come back from a file
/// already read.
enum AirDropInbox {
    static let seenKey = "receivedPostingFiles"

    static func newFiles() -> [URL] {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(
                at: downloads, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return [] }
        let seen = Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? [])
        return files
            .filter { $0.pathExtension.lowercased() == "jobell" && !seen.contains(key(for: $0)) }
            .sorted { modified($0) < modified($1) }
    }

    static func markSeen(_ url: URL) {
        var seen = UserDefaults.standard.stringArray(forKey: seenKey) ?? []
        let key = key(for: url)
        guard !seen.contains(key) else { return }
        seen.append(key)
        UserDefaults.standard.set(Array(seen.suffix(500)), forKey: seenKey)
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private static func key(for url: URL) -> String {
        "\(url.lastPathComponent)|\(modified(url).timeIntervalSince1970)"
    }
}
