import SwiftUI
import JobellKit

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
            ScrollView { cards }
            .onChange(of: editing) { _, new in
                guard let new else { return }
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
        .background(Theme.canvas)
    }

    /// The cards apart from their scroll view, so they can also be rendered to an image.
    var cards: some View {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header
                    ForEach(model.session.suggestions) { suggestion in
                        SuggestionCard(
                            suggestion: suggestion,
                            model: model,
                            isSelected: editing == suggestion.id,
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Suggestions")
                .font(.title3.weight(.semibold))
            ProgressView(value: Double(model.reviewedCount), total: Double(max(model.totalCount, 1)))
                .tint(model.canExport ? .green : Theme.brand)
            Text("\(model.reviewedCount) of \(model.totalCount) reviewed")
                .font(.callout).foregroundStyle(.secondary)
            if !model.canExport, model.totalCount > 0 {
                Text("Export unlocks when every suggestion has a decision.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message = model.exportMessage {
                Label(message, systemImage: model.exportFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(model.exportFailed ? Color.orange : model.isExporting ? Color.secondary : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 2)
    }
}

/// One suggestion as a card (Human Interface Guidelines: a clear hierarchy - status, the proposed
/// wording, why, where it came from, then the decision).
private struct SuggestionCard: View {
    let suggestion: Suggestion
    let model: ReviewModel
    let isSelected: Bool
    @Binding var editing: String?
    @Binding var editText: String

    private var isEditing: Bool { editing == suggestion.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusPill(status: suggestion.status)

            if suggestion.status == .editedManual {
                // Brief 16.2: the validator deliberately does not check what the user writes,
                // so the interface has to say so rather than let it look verified.
                Label("Written by you, not checked against your documents", systemImage: "pencil")
                    .font(.caption)
                    .foregroundStyle(.blue)
            }

            if suggestion.collectiveVoiceEvidence {
                // Measured, not hypothetical: a portfolio saying "we utilize Rust" does not say
                // who wrote it, and no model can recover that from the text.
                Label("The evidence says \"we\", not \"I\". Check this was your own work.",
                      systemImage: "person.2.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if isEditing {
                TextEditor(text: $editText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 110)
                    .background(Theme.canvas, in: .rect(cornerRadius: 8))
                HStack {
                    Button("Save my wording") {
                        model.decide(suggestion.id, .editedManual, manualText: editText)
                        editing = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    Button("Cancel") { editing = nil }
                }
            } else {
                Text(suggestion.status == .editedManual ? suggestion.finalText : suggestion.proposedText)
                    .font(.body)
                    .foregroundStyle(suggestion.status == .rejected ? .secondary : .primary)
                    .strikethrough(suggestion.status == .rejected)
                    .fixedSize(horizontal: false, vertical: true)

                WhyCallout(reason: suggestion.reason)

                if !suggestion.evidenceIds.isEmpty {
                    // Brief 0.2: a claim the user cannot trace is a claim they cannot judge.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Based on").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(suggestion.evidenceIds, id: \.self) { id in
                            Label(EvidenceName.readable(id), systemImage: "doc.text")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // No "accept all": every line is a claim about this person and gets its own
                // decision (brief 16.2).
                HStack(spacing: 8) {
                    Button { model.decide(suggestion.id, .accepted) } label: {
                        Label("Accept", systemImage: "checkmark")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    Button { model.decide(suggestion.id, .rejected) } label: {
                        Label("Reject", systemImage: "xmark")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button {
                        editText = suggestion.finalText
                        editing = suggestion.id
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.brand)
                }
                .controlSize(.regular)
            }
        }
        .padding(14)
        .background(Theme.surface, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? Theme.brand : Color.black.opacity(0.06), lineWidth: isSelected ? 2 : 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

/// The reason for a suggestion, marked like highlighter on paper so it is read rather than
/// skimmed past - the user asked for it to stand out.
private struct WhyCallout: View {
    let reason: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "lightbulb.fill")
                .foregroundStyle(Theme.highlightInk)
            VStack(alignment: .leading, spacing: 2) {
                Text("Why this helps")
                    .font(.caption.weight(.bold))
                Text(reason)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.highlightInk)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.highlight, in: .rect(cornerRadius: 8))
    }
}

private struct StatusPill: View {
    let status: SuggestionStatus

    var body: some View {
        Text(SuggestionStyle.label(for: status))
            .font(.caption.weight(.semibold))
            .foregroundStyle(SuggestionStyle.accent(for: status))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(SuggestionStyle.accent(for: status).opacity(0.14), in: .capsule)
    }
}

/// "coding-portfolio-2#24" as a person would say it: "Coding Portfolio 2, passage 25".
enum EvidenceName {
    /// Kept in capitals: "Ai Engineer Resume" reads as a typo.
    static let acronyms: Set<String> = ["ai", "ml", "llm", "nlp", "cv", "ui", "ux", "ios", "api", "pdf", "hr"]

    static func readable(_ id: String) -> String {
        let parts = id.split(separator: "#", maxSplits: 1)
        let document = parts.first.map {
            $0.split(separator: "-").map { word in
                acronyms.contains(word.lowercased()) ? word.uppercased() : word.prefix(1).uppercased() + word.dropFirst()
            }.joined(separator: " ")
        } ?? id
        guard parts.count == 2, let index = Int(parts[1]) else { return document }
        return "\(document), passage \(index + 1)"
    }
}
