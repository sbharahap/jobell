import JobFitKit
import PhotosUI
import SwiftUI

/// Capture and analyse one posting: pasted, from screenshots, or from its address.
struct PostingTab: View {
    @Bindable var model: ReviewModel
    @State private var photos: [PhotosPickerItem] = []
    @State private var urlInput = ""
    /// Asked per fetch and cleared either way, so agreeing once never covers the next address
    /// (brief 0.4).
    @State private var pendingHost: String?
    @State private var browsingFeeds = false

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
                } header: {
                    Text("The job posting")
                } footer: {
                    Text("Paste it, read it from screenshots, or fetch it. Nothing about you is sent anywhere.")
                }

                Section {
                    Button("Analyse posting") { Task { await model.analysePosting() } }
                        .disabled(model.postingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || model.modelUnavailable != nil)
                    if model.extraction != nil {
                        Button(model.isTracked ? "Tracked" : "Track this posting") { model.trackPosting() }
                            .disabled(model.isTracked)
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
                if let message = model.postingMessage {
                    Section { Text(message).font(.callout).foregroundStyle(.secondary) }
                }

                if let summary = model.eligibilitySummary, let extraction = model.extraction {
                    Section("Work permit and location") {
                        Text(summary)
                        ForEach(extraction.eligibility == .unclear ? [] : extraction.eligibilitySignals, id: \.self) {
                            Text("\u{201C}\($0)\u{201D}").font(.caption).italic().foregroundStyle(.secondary)
                        }
                        Text("This reading is often wrong, so go by the quoted lines. Nothing is hidden because of it.")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }

                if model.isTracked { ReminderSection(model: model) }

                if let extraction = model.extraction,
                   !(extraction.requiredPoints.isEmpty && extraction.requiredSkills.isEmpty) {
                    Section { PointChecksView(model: model) }
                }

                if model.extraction != nil {
                    Section {
                        Label("Tailor your resume for this posting on your Mac, where each suggestion is shown in place in the whole document.", systemImage: "laptopcomputer")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Posting")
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

private struct ReminderSection: View {
    @Bindable var model: ReviewModel

    var body: some View {
        Section {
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
        } header: {
            Text("Remind me to apply")
        } footer: {
            Text("Adds one reminder to your Reminders app. A posting with no closing date needs a date you choose.")
        }
        .alert("Add this reminder?", isPresented: .constant(model.pendingReminder != nil)) {
            Button("Cancel", role: .cancel) { model.pendingReminder = nil }
            Button("Add reminder") { Task { await model.confirmReminder() } }
        } message: {
            if let plan = model.pendingReminder {
                Text("\"\(plan.title)\" will be added to Reminders, due \(ReviewModel.readable(plan.due)).")
            }
        }
    }
}
