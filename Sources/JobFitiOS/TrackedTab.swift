import JobFitKit
import SwiftUI

/// The same list the widget shows, with the same action.
struct TrackedTab: View {
    @State private var postings: [PostingSnapshot] = []
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if postings.isEmpty {
                    Text("Nothing tracked yet. Analyse a posting and tap Track.").foregroundStyle(.secondary)
                }
                ForEach(postings) { posting in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(posting.company.isEmpty ? posting.title : posting.company).font(.headline)
                            Text(posting.title).font(.caption).foregroundStyle(.secondary)
                            Text(posting.deadline.map { "Closes \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "No deadline stated")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("Applied") { markApplied(posting) }.buttonStyle(.bordered)
                    }
                }
                if let message { Text(message).font(.caption).foregroundStyle(.orange) }
            }
            .navigationTitle("Tracked")
            .refreshable { load() }
            .onAppear { load() }
        }
    }

    private func load() {
        do {
            postings = try PostingStore.unapplied(at: KnowledgeStore.defaultURL(), limit: 100)
        } catch {
            message = "Could not read tracked postings: \(error.localizedDescription)"
        }
    }

    private func markApplied(_ posting: PostingSnapshot) {
        do {
            try PostingStore.markApplied(id: posting.id, at: KnowledgeStore.defaultURL())
            load()
        } catch {
            message = "Could not mark it applied: \(error.localizedDescription)"
        }
    }
}
