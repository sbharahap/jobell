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

    private var pages: [ResumePaginator.DisplayPage] {
        guard let document = model.previewDocument else { return [] }
        return ResumePaginator.paginate(document)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                pagesView
            }
            .background(Theme.canvas)
            .onChange(of: editing) { _, new in
                guard let new else { return }
                withAnimation {
                    proxy.scrollTo(new, anchor: .center)
                }
            }
        }
    }

    /// All pages laid out with distinct separation gaps and page break indicators.
    var pagesView: some View {
        VStack(spacing: 28) {
            if pages.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("No resume loaded")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 400)
            } else {
                ForEach(pages) { page in
                    pageSheet(page)

                    if page.pageNumber < page.totalPages {
                        pageBreakIndicator(nextPage: page.pageNumber + 1, totalPages: page.totalPages)
                    }
                }
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    /// Backward compatibility alias for the rendered sheet content.
    var page: some View {
        pagesView
    }

    /// A single discrete sheet of paper on the grey desk canvas.
    private func pageSheet(_ page: ResumePaginator.DisplayPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Sheet Top Header Bar
            HStack(alignment: .center) {
                if page.isFirstPage {
                    Text("RESUME")
                        .font(.caption2.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.tertiary)
                } else if let document = model.previewDocument {
                    Text(document.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Page \(page.pageNumber) of \(page.totalPages)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.08), in: .capsule)
            }
            .padding(.bottom, page.isFirstPage ? 14 : 20)

            // Sheet Body Content
            VStack(alignment: .leading, spacing: 18) {
                if page.isFirstPage, let document = model.previewDocument {
                    header(document)
                }
                ForEach(page.sections) { section in
                    displaySectionView(section)
                }
            }

            Spacer(minLength: 28)

            // Sheet Bottom Footer
            VStack(spacing: 8) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.12))
                    .frame(height: 1)
                HStack {
                    if let document = model.previewDocument, let contact = document.contactLines.first {
                        Text(contact)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text("\(page.pageNumber) / \(page.totalPages)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 44)
        .padding(.vertical, 36)
        .frame(maxWidth: 780, minHeight: 960, alignment: .topLeading)
        .background(Theme.surface, in: .rect(cornerRadius: 4))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.secondary.opacity(0.12), lineWidth: 0.5)
        )
    }

    /// Visual page break divider between sheets.
    private func pageBreakIndicator(nextPage: Int, totalPages: Int) -> some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.secondary.opacity(0.0), Color.secondary.opacity(0.25)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)

            HStack(spacing: 6) {
                Image(systemName: "doc.text.fill")
                    .font(.caption2)
                    .foregroundStyle(Theme.brand)
                Text("Page Break  ·  Page \(nextPage) of \(totalPages)")
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Theme.surface)
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            )
            .overlay(
                Capsule()
                    .stroke(Color.secondary.opacity(0.20), lineWidth: 1)
            )

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color.secondary.opacity(0.25), Color.secondary.opacity(0.0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
        }
        .frame(maxWidth: 780)
        .padding(.vertical, 6)
    }

    private func displaySectionView(_ section: ResumePaginator.DisplaySection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(section.isContinuation ? "\(section.title.uppercased()) (CONTINUED)" : section.title.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.brand)
                if section.isContinuation {
                    Text("continued from previous page")
                        .font(.caption2.italic())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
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
            let hasHeading = !entry.heading.trimmingCharacters(in: .whitespaces).isEmpty || entry.dates != nil
            VStack(alignment: .leading, spacing: 4) {
                if hasHeading {
                    HStack(alignment: .firstTextBaseline) {
                        entryHeadingView(entry)
                        Spacer()
                        if let dates = entry.dates {
                            Text(dates).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                if let subheading = entry.subheading, !subheading.isEmpty {
                    Text(subheading).font(.callout).italic().foregroundStyle(.secondary)
                }
                ForEach(entry.bullets, id: \.slotID) { bullet in
                    bulletView(bullet)
                }
            }
            .padding(.top, hasHeading ? 4 : 0)
        }
    }

    private func entryHeadingView(_ entry: ResumeDocument.Entry) -> some View {
        JustifiedText(
            text: entry.heading,
            links: entry.headingLinks,
            font: .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .semibold),
            justified: false
        )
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
            JustifiedText(
                text: bullet.text,
                links: bullet.links,
                font: .preferredFont(forTextStyle: .body)
            )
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
        .id(suggestion?.id ?? bullet.slotID)
    }

    private func header(_ document: ResumeDocument) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(document.name).font(.system(size: 26, weight: .bold))
            contactLinesView(document.contactLines)
        }
    }

    private func contactLinesView(_ lines: [String]) -> some View {
        let partitions = ResumePDFRenderer.contactLinesPartitioned(lines)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<partitions.count, id: \.self) { pIdx in
                let partition = partitions[pIdx]
                HStack(spacing: 8) {
                    ForEach(0..<partition.count, id: \.self) { itemIdx in
                        if itemIdx > 0 {
                            Text("·").foregroundStyle(.tertiary)
                        }
                        contactItemView(partition[itemIdx])
                    }
                }
                .font(.callout)
            }
        }
    }

    @ViewBuilder
    private func contactItemView(_ item: String) -> some View {
        let trimmed = item.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("@") {
            Link(trimmed, destination: URL(string: "mailto:\(trimmed)") ?? URL(fileURLWithPath: "/"))
                .foregroundStyle(Theme.brand)
                .underline()
        } else if trimmed.lowercased().contains("linkedin.com") || trimmed.lowercased().contains("github.com") {
            let urlString = trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"
            if let url = URL(string: urlString) {
                Link(trimmed, destination: url)
                    .foregroundStyle(Theme.brand)
                    .underline()
            } else {
                Text(trimmed).foregroundStyle(.secondary)
            }
        } else if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"), let url = URL(string: trimmed) {
            Link(trimmed, destination: url)
                .foregroundStyle(Theme.brand)
                .underline()
        } else {
            Text(trimmed).foregroundStyle(.secondary)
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
