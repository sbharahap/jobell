import JobFitKit
import SwiftUI
import UniformTypeIdentifiers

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
                case .empty:
                    StartPanel(model: model)
                case .loading(let message):
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(message).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    FailurePanel(message: message) { model.stage = .empty }
                case .ready:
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
        VStack(alignment: .leading, spacing: 18) {
            Text("Tailor your resume to a posting")
                .font(.title2.weight(.semibold))
            Text("Your resume file is never changed. Suggestions live here until you accept or edit them, and the finished document is only built when you export.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Choose resume file…") { chooseTemplate() }
            Text("LaTeX, PDF, Markdown or plain text.")
                .font(.caption).foregroundStyle(.secondary)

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
                Text("What the posting asks for")
                    .font(.headline)
                Text("One requirement per line.")
                    .font(.caption).foregroundStyle(.secondary)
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
        .frame(maxWidth: 560, alignment: .leading)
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
        model.loadTemplate(url)
        model.stage = .empty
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
