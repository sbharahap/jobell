import SwiftUI
import UniformTypeIdentifiers
import JobFitKit

/// The review screen from brief 16.1 and 19: the whole resume in the middle, suggestions as
/// cards down the right in the order they appear in the document.
///
/// Showing the full document rather than a stack of loose sentence cards is the point. The user
/// is deciding what their resume will say, and that judgement needs the surrounding text.
struct ResumeReviewScreen: View {
    @State private var model = ReviewModel()
    @State private var editing: String?
    @State private var editText = ""

    var body: some View {
        NavigationStack {
            Group {
                switch model.stage {
                case .setup:
                    ScrollView { StartPanel(model: model) }
                case .working(let message):
                    WorkingPanel(message: message)
                case .failed(let message):
                    FailurePanel(message: message) { model.stage = .setup }
                case .reviewing:
                    reviewLayout
                }
            }
            .navigationTitle("Tailor resume")
            .toolbar { toolbar }
        }
        .frame(minWidth: 900, minHeight: 600)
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
            if case .reviewing = model.stage {
                Button {
                    model.stage = .setup
                } label: {
                    Label("Back to setup", systemImage: "chevron.left")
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
            .disabled(!model.canExport)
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
        model.exportPDF(to: url)
    }
}

// MARK: - Start

private struct StartPanel: View {
    @Bindable var model: ReviewModel
    @State private var urlInput = ""
    /// Set while the user is being asked to approve one fetch, to one host. Cleared either way,
    /// so approval never carries over to the next address (brief 0.4).
    @State private var pendingHost: String?
    @State private var pendingURL: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Tailor your resume to a posting")
                .font(.title2.weight(.semibold))
            Text("Your resume file is never changed. Suggestions live here until you accept or edit them, and the finished document is only built when you export.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Step one, and the app cannot do anything without it: every suggestion must cite
            // evidence from the user's own documents (brief 0.2).
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Your documents")
                        .font(.headline)
                    Text("Resume, portfolio, project write-ups, transcripts. PDF, Word, rich text, Markdown or images, several at a time; slides need exporting to PDF first. Suggestions may only use facts these contain.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Add documents…") { chooseDocuments() }
                        if model.indexedChunks > 0 {
                            Label("\(model.indexedChunks) passages ready", systemImage: "checkmark.circle")
                                .font(.caption).foregroundStyle(.green)
                        }
                    }
                    if let message = model.indexMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.indexedDocuments.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("In your documents now")
                                .font(.caption.weight(.semibold))
                            ForEach(model.indexedDocuments) { document in
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                                    Text(document.filename).lineLimit(1).truncationMode(.middle)
                                    Text("\(document.kind), \(document.passages) passages")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }

            Text("2. The resume to tailor")
                .font(.headline)
            Button("Choose resume file…") { chooseTemplate() }
            Text("PDF, LaTeX, Markdown or plain text. A .tex file keeps your own layout exactly; anything else is typeset with a built-in template.")
                .font(.caption).foregroundStyle(.secondary)

            if let summary = model.sourceSummary {
                Label(summary, systemImage: "doc.text.magnifyingglass")
                    .font(.caption).foregroundStyle(.secondary)
                Label(model.exportRouteDescription, systemImage: "square.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(model.exportRoute == .nativeBecauseNoEngine ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.sourceWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.sourceWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(.orange.opacity(0.08), in: .rect(cornerRadius: 6))
            }

            if model.document != nil {
                Divider()
                Text("3. The job posting")
                    .font(.headline)
                Text("Paste it, read it from screenshots, or fetch it from its address. Analysing it fills in the requirements below and lets you track it in the widget.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Screenshots...") { chooseScreenshots() }
                    TextField("https://...", text: $urlInput)
                        .textFieldStyle(.roundedBorder)
                    Button("Fetch") { askBeforeFetching() }
                        .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                TextEditor(text: $model.postingText)
                    .font(.body.monospaced())
                    .frame(height: 140)
                    .border(.quaternary)

                HStack(spacing: 10) {
                    Button("Analyse posting") {
                        model.postingKind = model.postingKind == "paste" ? "paste" : model.postingKind
                        Task { await model.analysePosting() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.postingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let extraction = model.extraction {
                        Button(model.isTracked ? "Tracked" : "Track this posting") {
                            model.trackPosting()
                        }
                        .disabled(model.isTracked)
                        Text(trackingHint(extraction))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if !model.postingWarnings.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.postingWarnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .background(.orange.opacity(0.08), in: .rect(cornerRadius: 6))
                }

                if let message = model.postingMessage {
                    Text(message)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let summary = model.eligibilitySummary, let extraction = model.extraction {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Work permit and location")
                                .font(.subheadline.weight(.semibold))
                            Text(summary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(extraction.eligibilitySignals, id: \.self) { quote in
                                Text("\u{201C}\(quote)\u{201D}")
                                    .font(.caption).italic()
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            // Said every time, because the reading is wrong often enough that the
                            // quotes, not the sentence above, are what to go by.
                            Text("This reading is often wrong, so go by the quoted lines. Nothing is hidden or skipped because of it; whether to apply is your call.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }
                }

                if let extraction = model.extraction,
                   !(extraction.requiredPoints.isEmpty && extraction.requiredSkills.isEmpty) {
                    PointChecksView(model: model)
                }

                if model.isTracked {
                    Divider()
                    Text("Remind me to apply")
                        .font(.headline)
                    Text("Adds one reminder to your Reminders app. JobFit never reads what is already there, and it never picks a date the posting does not state \u{2014} if there is no closing date, choose one yourself.")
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
                        DatePicker(
                            "Remind me on", selection: $model.reminderManualDate,
                            displayedComponents: .date)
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

                Divider()
                Text("4. What the posting asks for")
                    .font(.headline)
                Text("Filled in by the analysis above, and yours to correct. They decide what each rewrite leads with; nothing here is ever claimed on your behalf.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $model.requirements)
                    .font(.body.monospaced())
                    .frame(height: 120)
                    .border(.quaternary)
                Button("Draft suggestions") {
                    Task { await model.generateSuggestions() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.requirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: 620, alignment: .leading)
        .task { model.refreshIndexCount() }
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
    }

    /// Says why a reminder may not be schedulable, at the moment the posting is tracked rather
    /// than later when nothing appears (brief 13).
    private func trackingHint(_ extraction: JobExtraction) -> String {
        extraction.applyDeadline == nil
            ? "No deadline stated, so it will show without a countdown."
            : "Deadline \(extraction.applyDeadline ?? "")."
    }

    private func askBeforeFetching() {
        let text = urlInput.trimmingCharacters(in: .whitespaces)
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

/// A spinner with a count, not just a spinner.
///
/// Without the number there is no way to tell work that is slow from work that has stopped, and
/// "it just keeps loading" is not a report anyone can act on. Extraction is three model calls
/// and takes a few seconds; anything past that is worth saying out loud.
private struct WorkingPanel: View {
    let message: String
    @State private var elapsed = 0

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(message).foregroundStyle(.secondary)
            Text("\(elapsed)s")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
            if elapsed > 45 {
                Text("This is taking longer than it should. Console.app, filtered on \"JobFit\", shows what step it is on.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(tick) { _ in elapsed += 1 }
    }
}

/// Each requirement point with what checking it against the documents produced (option A).
///
/// Three outcomes are worded apart on purpose. "Not shown in your documents" is about the user;
/// "could not be verified" is about the check; "yours to judge" is about what code can check at
/// all. Collapsing any two of them would tell the user something the system does not know.
private struct PointChecksView: View {
    @Bindable var model: ReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("How your documents compare")
                    .font(.headline)
                Spacer()
                Button(model.pointChecks.isEmpty ? "Check against my documents" : "Check again") {
                    Task { await model.checkPoints() }
                }
                .disabled(model.pointProgress?.hasPrefix("Checking") == true)
            }
            Text("Points naming a technology are checked in code against your documents. Points naming nothing code can match are shown with the closest passages and left to you; they are never counted as missing.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let progress = model.pointProgress {
                Text(progress).font(.caption).foregroundStyle(.secondary)
            }

            ForEach(model.pointChecks) { check in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if check.point.isPreferred {
                            Text("Preferred").font(.caption2)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: .capsule)
                        }
                        Text(check.point.text)
                            .font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(check.results, id: \.skill) { result in
                        ResultRow(result: result, passages: model.passages,
                                  showsSubject: !check.point.named.isEmpty)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quinary, in: .rect(cornerRadius: 6))
            }
        }
    }
}

private struct ResultRow: View {
    let result: SkillResult
    let passages: [String: String]
    let showsSubject: Bool

    private var label: (String, Color) {
        switch result.classification {
        case .evidenced: ("Shown in your documents", .green)
        case .notEvidenced where result.wasDowngraded: ("Claimed, but could not be verified", .orange)
        case .notEvidenced: ("Not shown in your documents", .secondary)
        case .yourCall: ("Yours to judge", .blue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if showsSubject { Text(result.skill).font(.caption.weight(.semibold)) }
                Text(label.0).font(.caption).foregroundStyle(label.1)
            }
            ForEach(result.evidenceIds.prefix(2), id: \.self) { id in
                if let text = passages[id] {
                    Text("\u{201C}\(text.prefix(220))\(text.count > 220 ? "…" : "")\u{201D}")
                        .font(.caption2).italic()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct FailurePanel: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text(message)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 480)
            Button("Back", action: retry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
