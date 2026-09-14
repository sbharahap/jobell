import JobFitKit
import SwiftUI
import UniformTypeIdentifiers

/// Choose the resume, draft suggestions, decide each one, export.
///
/// A list rather than the Mac's document-with-margin layout, which does not fit a phone. Export
/// uses the native renderer: iOS cannot run LaTeX (brief 16), so a .tex template's own layout is
/// a Mac feature.
struct ResumeTab: View {
    @Bindable var model: ReviewModel
    @State private var choosing = false
    @State private var editing: Suggestion?
    @State private var editText = ""
    @State private var exported: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choosing = true } label: { Label("Choose resume file", systemImage: "doc") }
                    if let summary = model.sourceSummary {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.sourceWarnings, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                } header: { Text("The resume to tailor") }

                if model.document != nil {
                    Section {
                        DisclosureGroup("What the posting asks for") {
                            TextEditor(text: $model.requirements).frame(minHeight: 120).font(.caption)
                        }
                        Button("Draft suggestions") { Task { await model.generateSuggestions() } }
                            .disabled(model.requirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } footer: {
                        Text("Filled in when you analyse a posting. Nothing here is ever claimed on your behalf.")
                    }
                }

                if !model.session.suggestions.isEmpty {
                    Section {
                        ForEach(model.session.suggestions) { SuggestionRow(suggestion: $0, model: model, onEdit: startEditing) }
                    } header: {
                        Text("\(model.reviewedCount) of \(model.totalCount) reviewed")
                    } footer: {
                        Text("Export unlocks when every suggestion has a decision.")
                    }
                    Section {
                        Button("Export PDF") { export() }.disabled(!model.canExport)
                        if let exported { ShareLink("Share or save the PDF", item: exported) }
                        if let message = model.exportMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle("Resume")
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText, UTType(filenameExtension: "tex") ?? .plainText]) { result in
                guard case .success(let url) = result, let copy = DocumentsTab.localCopies(of: [url]).first else { return }
                model.loadTemplate(copy)
            }
            .sheet(item: $editing) { suggestion in
                NavigationStack {
                    TextEditor(text: $editText).padding()
                        .navigationTitle("Your own wording")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Save") {
                                    model.decide(suggestion.id, .editedManual, manualText: editText)
                                    editing = nil
                                }
                            }
                        }
                }
            }
        }
    }

    private func startEditing(_ suggestion: Suggestion) {
        editText = suggestion.finalText
        editing = suggestion
    }

    private func export() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("resume-tailored.pdf")
        model.exportPDF(to: url)
        exported = FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

private struct SuggestionRow: View {
    let suggestion: Suggestion
    let model: ReviewModel
    let onEdit: (Suggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(suggestion.originalText).font(.caption).foregroundStyle(.secondary).strikethrough(suggestion.status == .accepted)
            Text(suggestion.status == .editedManual ? suggestion.finalText : suggestion.proposedText).font(.callout)
            Text(suggestion.reason).font(.caption2).foregroundStyle(.tertiary)
            if suggestion.collectiveVoiceEvidence {
                Label("The evidence says \"we\", not \"I\". Check this was your own work.", systemImage: "person.2")
                    .font(.caption2).foregroundStyle(.orange)
            }
            HStack {
                Button("Accept") { model.decide(suggestion.id, .accepted) }
                    .buttonStyle(.bordered).tint(suggestion.status == .accepted ? .green : nil)
                Button("Reject") { model.decide(suggestion.id, .rejected) }
                    .buttonStyle(.bordered).tint(suggestion.status == .rejected ? .red : nil)
                Button("Edit") { onEdit(suggestion) }.buttonStyle(.bordered)
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }
}
