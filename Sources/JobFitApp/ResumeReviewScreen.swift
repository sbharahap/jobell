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
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(message).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Text("Resume, project write-ups, transcripts. PDF, text or Markdown, several at a time. Suggestions may only use facts these contain.")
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
                Text("3. What the posting asks for")
                    .font(.headline)
                Text("Paste the requirements from the job advert, one per line. They decide what each rewrite leads with; nothing here is ever claimed on your behalf.")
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
    }

    private func chooseDocuments() {
        let panel = NSOpenPanel()
        // Files and folders both, and several at once: someone gathering their evidence thinks
        // in documents, not in directories.
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf, .plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.prompt = "Add"
        panel.message = "Choose your resume, project write-ups and transcripts. You can pick several, or a whole folder."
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
