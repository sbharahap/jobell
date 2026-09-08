import JobFitKit
import SwiftUI

/// Suggestion cards down the right of the document, in the order the lines appear (brief 19,
/// part D).
///
/// Ordered rather than pixel-aligned to their lines, deliberately for this iteration: brief 16.1
/// notes that true alignment is a real layout problem, and brief 8 says correctness comes before
/// polish. Reading order makes it clear which card belongs to which line; exact alignment can
/// come later without changing anything here.
struct AnnotationPane: View {
    let model: ReviewModel
    @Binding var editing: String?
    @Binding var editText: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    header
                    ForEach(model.session.suggestions) { suggestion in
                        SuggestionCard(
                            suggestion: suggestion,
                            model: model,
                            editing: $editing,
                            editText: $editText
                        )
                        .id(suggestion.id)
                    }
                    if model.session.suggestions.isEmpty {
                        Text("No suggestions. Either the resume already suits this posting, or every draft failed its evidence check.")
                            .font(.callout).foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                }
                .padding(16)
            }
            .onChange(of: editing) { _, new in
                guard let new else { return }
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
        .background(.quaternary.opacity(0.25))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Suggestions")
                .font(.headline)
            Text("\(model.reviewedCount) of \(model.totalCount) reviewed")
                .font(.caption).foregroundStyle(.secondary)
            if !model.canExport, model.totalCount > 0 {
                Text("Export unlocks when every one has a decision.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let message = model.exportMessage {
                Text(message).font(.caption).foregroundStyle(.green)
            }
        }
    }
}

private struct SuggestionCard: View {
    let suggestion: Suggestion
    let model: ReviewModel
    @Binding var editing: String?
    @Binding var editText: String

    private var isEditing: Bool { editing == suggestion.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(SuggestionStyle.label(for: suggestion.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SuggestionStyle.accent(for: suggestion.status))
                Spacer()
            }

            if suggestion.status == .editedManual {
                // Brief 16.2: the validator deliberately does not check what the user writes,
                // so the interface has to say so rather than let it look verified.
                Label("Written by you, not checked against your documents", systemImage: "pencil")
                    .font(.caption2)
                    .foregroundStyle(.blue)
            }

            if suggestion.collectiveVoiceEvidence {
                // Measured, not hypothetical: a portfolio saying "we utilize Rust" does not say
                // who wrote it, and no model can recover that from the text.
                Label("The evidence says \"we\", not \"I\". Check this was your own work.",
                      systemImage: "person.2")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if isEditing {
                TextEditor(text: $editText)
                    .font(.callout)
                    .frame(height: 90)
                    .border(.quaternary)
                HStack {
                    Button("Save my wording") {
                        model.decide(suggestion.id, .editedManual, manualText: editText)
                        editing = nil
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Cancel") { editing = nil }
                }
            } else {
                Text(suggestion.proposedText)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                if suggestion.status == .editedManual {
                    Divider()
                    Text(suggestion.finalText)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(suggestion.reason)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !suggestion.evidenceIds.isEmpty {
                    // Brief 0.2: a claim the user cannot trace is a claim they cannot judge.
                    Text("Evidence: " + suggestion.evidenceIds.joined(separator: ", "))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                // No "accept all": every line is a claim about this person and gets its own
                // decision (brief 16.2).
                HStack(spacing: 6) {
                    Button("Accept") { model.decide(suggestion.id, .accepted) }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    Button("Reject") { model.decide(suggestion.id, .rejected) }
                    Button("Edit") {
                        editText = suggestion.finalText
                        editing = suggestion.id
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(SuggestionStyle.accent(for: suggestion.status))
                .frame(width: 3)
        }
        .clipShape(.rect(cornerRadius: 8))
    }
}
