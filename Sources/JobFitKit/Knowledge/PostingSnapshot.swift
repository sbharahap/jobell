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
    /// The reminder already scheduled for this posting, if any, so a second request updates it
    /// instead of adding a duplicate.
    public let reminderID: String?

    public init(
        id: String, title: String, company: String, deadline: Date?, applyURL: String?,
        reminderID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.company = company
        self.deadline = deadline
        self.applyURL = applyURL
        self.reminderID = reminderID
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
                    deadline: $0.deadlineDate, applyURL: $0.applyURL,
                    reminderID: $0.reminderID)
            }
    }

    /// Saves a posting, or updates the one already stored under the same id.
    ///
    /// `appliedAt` is deliberately never written here. Re-analysing a posting is a read, and if
    /// this reset it, a posting the user had already applied to would reappear in the widget as
    /// outstanding work (brief 17).
    public static func track(_ posting: StoredJobPosting, at url: URL) throws {
        let context = ModelContext(try container(at: url))
        let id = posting.id
        let existing = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id })).first

        if let existing {
            existing.title = posting.title
            existing.company = posting.company
            existing.applyDeadline = posting.applyDeadline
            existing.applyURL = posting.applyURL
            existing.eligibilityOutcome = posting.eligibilityOutcome
            existing.source = posting.source
        } else {
            context.insert(posting)
        }
        try context.save()
    }

    /// One posting by id, for a caller that needs its deadline before scheduling anything.
    public static func snapshot(id: String, at url: URL) throws -> PostingSnapshot? {
        let context = ModelContext(try container(at: url))
        guard let posting = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id })).first
        else { return nil }
        return PostingSnapshot(
            id: posting.id, title: posting.title, company: posting.company,
            deadline: posting.deadlineDate, applyURL: posting.applyURL,
            reminderID: posting.reminderID)
    }

    public static func setReminder(_ reminderID: String?, forPostingID id: String, at url: URL) throws {
        let context = ModelContext(try container(at: url))
        let matches = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id }))
        for posting in matches { posting.reminderID = reminderID }
        try context.save()
    }

    public static func markApplied(id: String, at url: URL, date: Date = Date()) throws {
        let context = ModelContext(try container(at: url))
        let matches = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id }))
        for posting in matches { posting.appliedAt = date }
        try context.save()
    }
}
