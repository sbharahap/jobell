import JobellKit
import SwiftUI

/// Every analysed posting: the ones being tracked, the ones only read, and the ones applied to.
/// The first group is the widget's list, with the same action.
struct PostingsTab: View {
    @Bindable var model: ReviewModel
    /// Switches to the Posting tab once a posting has been loaded there.
    let showPosting: () -> Void
    @State private var pendingDelete: PostingSnapshot?

    private var toApply: [PostingSnapshot] { model.savedPostings.filter { $0.isTracked && $0.appliedAt == nil } }
    private var analysed: [PostingSnapshot] { model.savedPostings.filter { !$0.isTracked && $0.appliedAt == nil } }
    private var applied: [PostingSnapshot] { model.savedPostings.filter { $0.appliedAt != nil } }

    var body: some View {
        NavigationStack {
            List {
                if model.savedPostings.isEmpty {
                    Text("Postings you analyse are kept here. Tracked ones also show in the widget.")
                        .foregroundStyle(.secondary)
                }
                section("To apply", toApply)
                section("Analysed, not tracked", analysed)
                section("Applied", applied)
            }
            .navigationTitle("Postings")
            .refreshable { model.refreshSavedPostings() }
            .onAppear { model.refreshSavedPostings() }
            .confirmationDialog(
                "Remove this posting?",
                isPresented: .constant(pendingDelete != nil), titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let posting = pendingDelete { model.deleteSaved(posting) }
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("A reminder already in your Reminders app stays there. With iCloud sync on, it is removed from your Mac too.")
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ postings: [PostingSnapshot]) -> some View {
        if !postings.isEmpty {
            Section(title) {
                ForEach(postings) { posting in
                    Button {
                        model.openSaved(posting)
                        showPosting()
                    } label: {
                        row(posting)
                    }
                    .tint(.primary)
                    .contextMenu {
                        if let file = model.postingFile(id: posting.id) {
                            ShareLink(item: file, preview: SharePreview(file.transfer.fileName)) {
                                Label("Send to Mac", systemImage: "laptopcomputer.and.arrow.down")
                            }
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Remove", role: .destructive) { pendingDelete = posting }
                            .tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        if posting.isTracked, posting.appliedAt == nil {
                            Button("Applied") { model.markApplied(posting) }.tint(.green)
                        }
                    }
                }
            }
        }
    }

    private func row(_ posting: PostingSnapshot) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(posting.company.isEmpty ? (posting.title.isEmpty ? "Untitled posting" : posting.title) : posting.company)
                    .font(.headline)
                if !posting.company.isEmpty, !posting.title.isEmpty {
                    Text(posting.title).font(.caption).foregroundStyle(.secondary)
                }
                Group {
                    if let appliedAt = posting.appliedAt {
                        Text("Applied \(appliedAt.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.green)
                    } else if let deadline = posting.deadline {
                        Text("Closes \(deadline.formatted(date: .abbreviated, time: .omitted))")
                            .foregroundStyle(deadline < Date().addingTimeInterval(86_400 * 2) ? Color.orange : Color.secondary)
                    } else {
                        Text("No deadline stated").foregroundStyle(.secondary)
                    }
                }
                .font(.caption2)
            }
            Spacer()
            if !posting.capturedOn.isEmpty {
                Image(systemName: posting.capturedOn == "Mac" ? "laptopcomputer" : "iphone")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}
