import JobellKit
import SwiftUI

/// Postings from the public boards that match the user's field (brief 11, decision 7).
///
/// A list, not an analysis: nothing here has been read by the model, and nothing is filtered by
/// work-permit rules, which are read when a posting is analysed (decision 1). Every row names its
/// board and links to the listing there, as Remote OK's and Remotive's terms require.
struct FeedListView: View {
    @Bindable var model: ReviewModel
    let onPick: () -> Void

    var body: some View {
        List {
            if model.isSearchingFeeds {
                HStack { ProgressView(); Text("Searching Remote OK, Remotive and We Work Remotely…") }
            }
            ForEach(model.feedProblems, id: \.self) {
                Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if !model.isSearchingFeeds && model.feedPostings.isEmpty && model.feedProblems.isEmpty {
                Text("No matching postings right now.").foregroundStyle(.secondary)
            }
            ForEach(model.feedPostings, id: \.listID) { posting in
                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        model.load(posting)
                        onPick()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(posting.title).font(.headline).multilineTextAlignment(.leading)
                            if !posting.company.isEmpty { Text(posting.company).foregroundStyle(.secondary) }
                            if !posting.location.isEmpty {
                                Text(posting.location).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 6) {
                        Link("View on \(posting.source.name)", destination: posting.url)
                        if let date = posting.publishedAt {
                            Text("· \(date.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.tertiary)
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 2)
            }
            Section {
                EmptyView()
            } footer: {
                Text("AI/ML, applied AI and data roles from Remote OK, Remotive and We Work Remotely. Remotive is checked at most every six hours, as it asks. Pick one to load it, then analyse it.")
            }
        }
        .task { if model.feedPostings.isEmpty && !model.isSearchingFeeds { await model.findPostings() } }
        .refreshable { await model.findPostings() }
    }
}
