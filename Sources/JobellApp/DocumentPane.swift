import AppKit
import SwiftUI
import JobellKit

/// The whole resume, with the lines that carry a suggestion marked according to what the user
/// has decided about them (brief 16.1, 19 part D).
///
/// Text shown is always `finalText`, so the page reads as the resume will actually export. A
/// pending line still shows the original wording: nothing is applied until it is chosen.
struct DocumentPane: View {
    let model: ReviewModel
    @Binding var editing: String?

    var body: some View {
        ScrollView { page }
            .background(Theme.canvas)
    }

    /// The sheet itself, apart from its scroll view so it can also be rendered to an image.
    var page: some View {
            VStack(alignment: .leading, spacing: 18) {
                if let document = model.previewDocument {
                    header(document)
                    ForEach(Array(document.sections.enumerated()), id: \.offset) { _, section in
                        sectionView(section)
                    }
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 40)
            .frame(maxWidth: 780, alignment: .leading)
            // A sheet of paper on a grey desk: the resume reads as the document it will become.
            .background(Theme.surface, in: .rect(cornerRadius: 4))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
            .padding(28)
            .frame(maxWidth: .infinity)
    }

    private func header(_ document: ResumeDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(document.name).font(.system(size: 26, weight: .bold))
            Text(document.contactLines.joined(separator: "  ·  "))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func sectionView(_ section: ResumeDocument.Section) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Theme.brand)
            Rectangle().fill(Theme.brand.opacity(0.35)).frame(height: 1)
            ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: ResumeDocument.Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(text).font(.body)
        case .labelled(let label, let value):
            Text(labelledText(label: label, value: value)).font(.body)
        case .entry(let entry):
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.heading).font(.body.weight(.semibold))
                    Spacer()
                    if let dates = entry.dates {
                        Text(dates).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let subheading = entry.subheading {
                    Text(subheading).font(.callout).italic().foregroundStyle(.secondary)
                }
                ForEach(entry.bullets, id: \.slotID) { bullet in
                    bulletView(bullet)
                }
            }
            .padding(.top, 4)
        }
    }

    /// Renders "label: value" with the label emphasised, as one `AttributedString` so the run
    /// stays a single `Text` (concatenating two `Text` with `+` is deprecated).
    private func labelledText(label: String, value: String) -> AttributedString {
        var prefix = AttributedString("\(label): ")
        prefix.font = .callout.weight(.semibold)
        return prefix + AttributedString(value)
    }

    private func bulletView(_ bullet: ResumeDocument.Bullet) -> some View {
        let suggestion = model.suggestion(forSlot: bullet.slotID)
        return HStack(alignment: .top, spacing: 8) {
            Text("\u{2022}").font(.callout).foregroundStyle(.secondary)
            JustifiedText(text: bullet.text, font: .preferredFont(forTextStyle: .body))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(SuggestionStyle.background(for: suggestion?.status), in: .rect(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if let suggestion {
                // A coloured edge rather than a filled block: the state has to be visible
                // without making the sentence itself harder to read.
                RoundedRectangle(cornerRadius: 2)
                    .fill(SuggestionStyle.accent(for: suggestion.status))
                    .frame(width: 3)
            }
        }
        .overlay {
            // The line whose card is selected, so the eye can move between page and margin.
            if let suggestion, editing == suggestion.id {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.brand, lineWidth: 2)
            }
        }
        .contentShape(.rect)
        .onTapGesture {
            if let suggestion { editing = suggestion.id }
        }
    }
}

/// One place deciding what each state looks like, so the document and the margin agree.
enum SuggestionStyle {
    static func accent(for status: SuggestionStatus?) -> Color {
        switch status {
        case .pending: .orange
        case .accepted: .green
        case .rejected: .red
        // Brief 16.2 requires manual edits to look different from anything the system checked.
        case .editedManual: .blue
        case nil: .clear
        }
    }

    static func background(for status: SuggestionStatus?) -> Color {
        guard let status else { return .clear }
        return accent(for: status).opacity(status == .rejected ? 0.05 : 0.10)
    }

    static func label(for status: SuggestionStatus) -> String {
        switch status {
        case .pending: "Suggestion"
        case .accepted: "Accepted"
        case .rejected: "Rejected, original kept"
        case .editedManual: "Edited by you"
        }
    }
}


/// A labelled skills line: the label bold, the value plain, justified as one block.
private struct JustifiedLabelled: NSViewRepresentable {
    let label: String
    let value: String

    private func attributed() -> NSAttributedString {
        let body = NSFont.preferredFont(forTextStyle: .body)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineBreakMode = .byWordWrapping
        // A wrapped value lines up under the first one rather than returning to the margin,
        // which is what stops the skills block reading as unrelated fragments.
        paragraph.headIndent = body.pointSize * 5.2

        let out = NSMutableAttributedString(string: label + ": ", attributes: [
            .font: NSFont.systemFont(ofSize: body.pointSize, weight: .semibold),
            .paragraphStyle: paragraph,
        ])
        out.append(NSAttributedString(string: value, attributes: [
            .font: body,
            .paragraphStyle: paragraph,
        ]))
        return out
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithAttributedString: attributed())
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isSelectable = true
        field.lineBreakMode = .byWordWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.attributedStringValue = attributed()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? nsView.frame.width
        guard width > 0, width.isFinite else { return nil }
        nsView.preferredMaxLayoutWidth = width
        return CGSize(width: width, height: nsView.fittingSize.height)
    }
}
