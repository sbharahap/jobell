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
        try SharedContainer.container(at: url)
    }

    /// Copies of one posting read as one: applied if any copy is, with any reminder a copy holds.
    static func merged(_ copies: [StoredJobPosting]) -> (StoredJobPosting, appliedAt: Date?, reminderID: String?) {
        let representative = copies.max { $0.capturedAt < $1.capturedAt }!
        return (representative, copies.compactMap(\.appliedAt).min(), copies.compactMap(\.reminderID).first)
    }

    /// Not applied to yet, soonest deadline first, then the undated ones.
    public static func unapplied(at url: URL, limit: Int = 4) throws -> [PostingSnapshot] {
        let context = ModelContext(try container(at: url))
        // All postings, not only the unapplied ones: a copy applied on another device has to be
        // able to hide its unapplied twin.
        let all = try context.fetch(FetchDescriptor<StoredJobPosting>())

        return Dictionary(grouping: all, by: \.id).values
            .map(merged)
            .filter { $0.appliedAt == nil }
            .sorted { lhs, rhs in
                let left = lhs.0, right = rhs.0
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
            .map { posting, _, reminderID in
                PostingSnapshot(
                    id: posting.id, title: posting.title, company: posting.company,
                    deadline: posting.deadlineDate, applyURL: posting.applyURL,
                    reminderID: reminderID)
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
            predicate: #Predicate { $0.id == id }))

        if existing.isEmpty {
            context.insert(posting)
        }
        // Every copy, since a synced store may hold more than one.
        for copy in existing {
            copy.title = posting.title
            copy.company = posting.company
            copy.applyDeadline = posting.applyDeadline
            copy.applyURL = posting.applyURL
            copy.eligibilityOutcome = posting.eligibilityOutcome
            copy.source = posting.source
        }
        try context.save()
    }

    /// One posting by id, for a caller that needs its deadline before scheduling anything.
    public static func snapshot(id: String, at url: URL) throws -> PostingSnapshot? {
        let context = ModelContext(try container(at: url))
        let copies = try context.fetch(FetchDescriptor<StoredJobPosting>(predicate: #Predicate { $0.id == id }))
        guard !copies.isEmpty else { return nil }
        let (posting, _, reminderID) = merged(copies)
        return PostingSnapshot(
            id: posting.id, title: posting.title, company: posting.company,
            deadline: posting.deadlineDate, applyURL: posting.applyURL,
            reminderID: reminderID)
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
