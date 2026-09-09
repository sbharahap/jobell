import Foundation
import SwiftData

/// A read-only view of a posting, safe to hand to a widget timeline (brief 17).
///
/// Plain values rather than SwiftData objects, because a timeline entry outlives the context
/// that produced it, and because the read has to happen off the main actor: WidgetKit's
/// provider callbacks are not isolated to it, and handing a completion handler across that
/// boundary is exactly what the compiler refuses.
public struct PostingSnapshot: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let company: String
    /// nil when the posting states no deadline, which the widget shows as such rather than
    /// filling in a date nobody wrote (brief 13).
    public let deadline: Date?
    public let applyURL: String?

    public init(id: String, title: String, company: String, deadline: Date?, applyURL: String?) {
        self.id = id
        self.title = title
        self.company = company
        self.deadline = deadline
        self.applyURL = applyURL
    }
}

/// Reads and writes the postings without touching the main actor.
///
/// A separate, deliberately tiny surface from `KnowledgeStore`: the widget and the intent need
/// two operations between them, and neither should have to adopt the app's isolation to get
/// them.
public enum PostingStore {
    static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(
            for: StoredDocument.self, StoredChunk.self, StoredJobPosting.self,
            configurations: ModelConfiguration(url: url)
        )
    }

    /// Not applied to yet, soonest deadline first, then the undated ones.
    public static func unapplied(at url: URL, limit: Int = 4) throws -> [PostingSnapshot] {
        let context = ModelContext(try container(at: url))
        let postings = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.appliedAt == nil }))

        return postings
            .sorted { left, right in
                switch (left.deadlineDate, right.deadlineDate) {
                case let (l?, r?): return l < r
                // A dated posting is the urgent one; an undated posting is not last because it
                // matters less, but because there is nothing to count down to.
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return left.capturedAt > right.capturedAt
                }
            }
            .prefix(limit)
            .map {
                PostingSnapshot(
                    id: $0.id, title: $0.title, company: $0.company,
                    deadline: $0.deadlineDate, applyURL: $0.applyURL)
            }
    }

    public static func markApplied(id: String, at url: URL, date: Date = Date()) throws {
        let context = ModelContext(try container(at: url))
        let matches = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id }))
        for posting in matches { posting.appliedAt = date }
        try context.save()
    }
}
