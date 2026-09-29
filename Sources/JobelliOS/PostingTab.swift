import JobellKit
import PhotosUI
import SwiftUI

/// Capture and analyse one posting: pasted, from screenshots, or from its address.
///
/// Once a posting is analysed the input folds away and the screen leads with what to do next.
/// Before, the result sat under the input with no order to it, and the user could not tell what
/// the app expected of them after pressing Analyse.
struct PostingTab: View {
    @Bindable var model: ReviewModel
    @State private var photos: [PhotosPickerItem] = []
    @State private var urlInput = ""
    /// Asked per fetch and cleared either way, so agreeing once never covers the next address
    /// (brief 0.4).
    @State private var pendingHost: String?
    @State private var browsingFeeds = false
    @State private var showingText = false

    var body: some View {
        NavigationStack {
            Form {
                if let unavailable = model.modelUnavailable {
                    Section {
                        Label(unavailable, systemImage: "hourglass")
                            .font(.callout).foregroundStyle(.orange)
                        Button("Check again") { model.refreshModelReadiness() }
                    }
                }

                if let extraction = model.extraction {
                    result(extraction)
                } else {
                    input
                }
            }
            .navigationTitle("Posting")
            .toolbar {
                if model.extraction != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { model.newPosting() } label: {
                            Label("New posting", systemImage: "square.and.pencil")
                        }
                    }
                }
            }
            .onChange(of: photos) { _, items in Task { await readScreenshots(items) } }
            .sheet(isPresented: $browsingFeeds) {
                NavigationStack {
                    FeedListView(model: model) { browsingFeeds = false }
                        .navigationTitle("New postings")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { browsingFeeds = false } } }
                }
            }
            .alert("Fetch this posting?", isPresented: .constant(pendingHost != nil)) {
                Button("Cancel", role: .cancel) { pendingHost = nil }
                Button("Fetch") {
                    pendingHost = nil
                    Task { await fetch() }
                }
            } message: {
                Text("This sends one request to \(pendingHost ?? "") to read the posting. Nothing from your own documents is sent.")
            }
        }
    }

    // MARK: Before analysis

    @ViewBuilder
    private var input: some View {
        Section {
            PhotosPicker(selection: $photos, matching: .images) {
                Label("Read from screenshots", systemImage: "photo.on.rectangle")
            }
            Button { browsingFeeds = true } label: {
                Label("Find new postings", systemImage: "magnifyingglass")
            }
            if let source = model.feedSource, model.postingKind.hasPrefix("feed:") {
                Link("From \(source.source.name): view the listing", destination: source.url).font(.caption)
            }
            HStack {
                TextField("https://…", text: $urlInput)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Fetch") { askBeforeFetching() }
                    .disabled(urlInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            postingEditor
        } header: {
            Text("The job posting")
        } footer: {
            Text("Paste it, read it from screenshots, or fetch it. Nothing about you is sent anywhere. You can also share a screenshot straight to Jobell from Photos or Instagram.")
        }

        Section {
            analyseButton
        } footer: {
            if let message = model.postingMessage { Text(message) }
        }
    }

    private var postingEditor: some View {
        TextEditor(text: $model.postingText)
            .frame(minHeight: 140)
            .font(.callout)
            // An empty white box gave no sign that the posting goes here.
            .overlay(alignment: .topLeading) {
                if model.postingText.isEmpty {
                    Text("Paste the job posting here")
                        .font(.callout).foregroundStyle(.tertiary)
                        .padding(.top, 8).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
    }

    private var analyseButton: some View {
        Button {
            Task { await model.analysePosting() }
        } label: {
            Label("Analyse posting", systemImage: "text.magnifyingglass")
                .frame(maxWidth: .infinity)
                .fontWeight(.semibold)
        }
        .disabled(model.postingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || model.modelUnavailable != nil)
    }

    // MARK: After analysis

    @ViewBuilder
    private func result(_ extraction: JobExtraction) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(extraction.title ?? "Untitled role")
                    .font(.title3.weight(.semibold))
                if let company = extraction.company, !company.isEmpty {
                    Text(company).foregroundStyle(.secondary)
                }
                Label(extraction.applyDeadline.map { "Closes \($0)" } ?? "No deadline stated", systemImage: "calendar")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(extraction.applyDeadline == nil ? Color.secondary : Color.orange)
            }
            .padding(.vertical, 4)
            if let message = model.postingMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }

        if !model.postingWarnings.isEmpty {
            Section {
                ForEach(model.postingWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange)
                }
            }
        }

        nextSteps

        if let summary = model.eligibilitySummary {
            Section("Work permit and location") {
                Text(summary)
                ForEach(extraction.eligibility == .unclear ? [] : extraction.eligibilitySignals, id: \.self) {
                    Text("\u{201C}\($0)\u{201D}").font(.caption).italic().foregroundStyle(.secondary)
                }
                Text("This reading is often wrong, so go by the quoted lines. Nothing is hidden because of it.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }

        if !(extraction.requiredPoints.isEmpty && extraction.requiredSkills.isEmpty) {
            Section { PointChecksView(model: model) }
        }

        Section {
            DisclosureGroup("Posting text", isExpanded: $showingText) {
                postingEditor
                analyseButton
            }
        } footer: {
            Text("Correct the text and analyse again if something was misread.")
        }
    }

    /// The order the app expects, each step saying whether it is done.
    private var nextSteps: some View {
        Section {
            StepRow(number: 1, title: "Track it",
                    detail: "Puts it in the widget and in Postings, where you can mark it applied.",
                    done: model.isTracked) {
                if !model.isTracked {
                    Button("Track") { model.trackPosting() }
                        .buttonStyle(.borderedProminent)
                }
            }
            StepRow(number: 2, title: "Set a reminder",
                    detail: model.isTracked
                        ? (model.reminderScheduled ? "Set in your Reminders app." : "Adds one reminder to your Reminders app. With no closing date, pick the date yourself.")
                        : "Available once it is tracked.",
                    done: model.reminderScheduled) { EmptyView() }
            if model.isTracked { reminderRows }
            StepRow(number: 3, title: "Compare with your documents",
                    detail: model.pointChecks.isEmpty
                        ? "See which requirements your documents already prove. Results are below."
                        : "Checked. Results are below.",
                    done: !model.pointChecks.isEmpty) {
                if model.pointChecks.isEmpty {
                    Button("Check") { Task { await model.checkPoints() } }
                        .buttonStyle(.bordered)
                        .disabled(model.pointProgress?.hasPrefix("Checking") == true)
                }
            }
            StepRow(number: 4, title: "Tailor your resume on your Mac",
                    detail: model.isTracked
                        ? (SyncSetting.isRequested()
                            ? "Synced to your Mac via iCloud. Open Jobell on your Mac to tailor your resume. You can also send via AirDrop below."
                            : "Send it to your Mac with AirDrop. Jobell on the Mac picks it up from Downloads with the analysis, so it is not read again.")
                        : "Track this posting to sync it to your Mac via iCloud, or send it with AirDrop below.",
                    done: false) {
                if let file = model.postingFile(id: model.openPostingID) {
                    ShareLink(item: file, preview: SharePreview(file.transfer.fileName)) {
                        Text("Send via AirDrop")
                    }
                    .buttonStyle(.bordered)
                }
            }
        } header: {
            Text("What to do next")
        }
        // Nothing reaches the Reminders app until this is answered (brief 0.5).
        .alert("Add this reminder?", isPresented: .constant(model.pendingReminder != nil)) {
            Button("Cancel", role: .cancel) { model.pendingReminder = nil }
            Button("Add reminder") { Task { await model.confirmReminder() } }
        } message: {
            if let plan = model.pendingReminder {
                Text("\"\(plan.title)\" will be added to Reminders, due \(ReviewModel.readable(plan.due)).")
            }
        }
    }

    /// The reminder's settings, inside step 2 rather than in a section of their own further down.
    @ViewBuilder
    private var reminderRows: some View {
        Group {
            Picker("When", selection: $model.reminderLead) {
                ForEach(ReminderPlanner.Lead.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if model.reminderLead == .manual {
                DatePicker("Remind me on", selection: $model.reminderManualDate, displayedComponents: .date)
            }
            Button(model.reminderScheduled ? "Reminder set" : "Set reminder") { model.prepareReminder() }
                .disabled(model.reminderScheduled)
            if let message = model.reminderMessage {
                Text(message).font(.caption).foregroundStyle(model.reminderScheduled ? Color.secondary : Color.orange)
            }
        }
        .padding(.leading, 40)
    }

    // MARK: Actions

    private func askBeforeFetching() {
        do {
            pendingHost = try PostingFetcher.host(of: urlInput)
        } catch {
            model.postingMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func fetch() async {
        do {
            model.postingText = try await PostingFetcher.fetch(urlInput)
            model.postingKind = "url"
            model.postingMessage = "Fetched. Check the text before analysing."
        } catch {
            model.postingMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Photos arrive as data, and the OCR path reads files, so each is written to a temporary
    /// file first. The images are not kept: after reading, only the text stays (brief 18).
    private func readScreenshots(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var urls: [URL] = []
        for (index, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("posting-\(index)-\(UUID().uuidString).png")
            if (try? data.write(to: url)) != nil { urls.append(url) }
        }
        await model.readPosting(fromScreenshots: urls)
        for url in urls { try? FileManager.default.removeItem(at: url) }
        photos = []
    }
}

private struct StepRow<Action: View>: View {
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Theme.brand.opacity(0.12))
                if done {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.callout.weight(.bold)).foregroundStyle(Theme.brand)
                }
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            action
        }
        .padding(.vertical, 2)
    }
}
