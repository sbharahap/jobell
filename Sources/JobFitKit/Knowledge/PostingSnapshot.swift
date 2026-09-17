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
    public let isTracked: Bool
    public let appliedAt: Date?
    public let capturedAt: Date
    /// "iPhone" or "Mac", empty for rows saved before it was recorded.
    public let capturedOn: String
    /// False for rows saved before the analysis was stored, which cannot be opened again.
    public let canOpen: Bool

    public init(
        id: String, title: String, company: String, deadline: Date?, applyURL: String?,
        reminderID: String? = nil, isTracked: Bool = true, appliedAt: Date? = nil,
        capturedAt: Date = Date(), capturedOn: String = "", canOpen: Bool = false
    ) {
        self.id = id
        self.title = title
        self.company = company
        self.deadline = deadline
        self.applyURL = applyURL
        self.reminderID = reminderID
        self.isTracked = isTracked
        self.appliedAt = appliedAt
        self.capturedAt = capturedAt
        self.capturedOn = capturedOn
        self.canOpen = canOpen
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

    /// Copies of one posting read as one: applied if any copy is, tracked if any copy is, with any
    /// reminder and any stored analysis a copy holds.
    static func merged(_ copies: [StoredJobPosting]) -> PostingSnapshot {
        let representative = copies.max { $0.capturedAt < $1.capturedAt }!
        return PostingSnapshot(
            id: representative.id, title: representative.title, company: representative.company,
            deadline: representative.deadlineDate, applyURL: representative.applyURL,
            reminderID: copies.compactMap(\.reminderID).first,
            isTracked: copies.contains(where: \.isTracked),
            appliedAt: copies.compactMap(\.appliedAt).min(),
            capturedAt: copies.map(\.capturedAt).min() ?? representative.capturedAt,
            capturedOn: copies.map(\.capturedOn).first { !$0.isEmpty } ?? "",
            canOpen: copies.contains { $0.analysis != nil })
    }

    /// Soonest deadline first, then the undated ones, newest first.
    static func byDeadline(_ lhs: PostingSnapshot, _ rhs: PostingSnapshot) -> Bool {
        switch (lhs.deadline, rhs.deadline) {
        case let (l?, r?): return l < r
        // A dated posting is the urgent one; an undated posting is not last because it
        // matters less, but because there is nothing to count down to.
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return lhs.capturedAt > rhs.capturedAt
        }
    }

    /// Every posting, one per id: what the widget reads is a filter of this.
    static func all(at url: URL) throws -> [PostingSnapshot] {
        let context = ModelContext(try container(at: url))
        // All copies, not only the unapplied ones: a copy applied on another device has to be
        // able to hide its unapplied twin.
        return Dictionary(grouping: try context.fetch(FetchDescriptor<StoredJobPosting>()), by: \.id)
            .values.map(merged)
    }

    /// Tracked and not applied to yet, soonest deadline first, then the undated ones. The widget's
    /// list: a posting only analysed, never tracked, is not work the user took on.
    public static func unapplied(at url: URL, limit: Int = 4) throws -> [PostingSnapshot] {
        Array(try all(at: url)
            .filter { $0.isTracked && $0.appliedAt == nil }
            .sorted(by: byDeadline)
            .prefix(limit))
    }

    /// Every analysed posting, newest first, for the history lists on both devices.
    public static func history(at url: URL) throws -> [PostingSnapshot] {
        try all(at: url).sorted { $0.capturedAt > $1.capturedAt }
    }

    /// Saves a posting as tracked, or marks the stored one tracked.
    public static func track(_ posting: StoredJobPosting, at url: URL) throws {
        posting.isTracked = true
        try save(posting, at: url)
    }

    /// Keeps an analysed posting in the history without tracking it. Tracking already given is
    /// kept: reading a posting again does not take it off the user's list.
    public static func remember(_ posting: StoredJobPosting, at url: URL) throws {
        posting.isTracked = false
        try save(posting, at: url)
    }

    /// Saves a posting, or updates the one already stored under the same id.
    ///
    /// `appliedAt` is deliberately never written here. Re-analysing a posting is a read, and if
    /// this reset it, a posting the user had already applied to would reappear in the widget as
    /// outstanding work (brief 17).
    static func save(_ posting: StoredJobPosting, at url: URL) throws {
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
            copy.isTracked = copy.isTracked || posting.isTracked
            if posting.analysis != nil {
                copy.analysis = posting.analysis
                copy.postingText = posting.postingText
            }
            if copy.capturedOn.isEmpty { copy.capturedOn = posting.capturedOn }
        }
        try context.save()
    }

    /// The stored text and analysis, ready to show again. nil when there is none to show.
    public static func capture(id: String, at url: URL) throws -> SharedCapture? {
        let context = ModelContext(try container(at: url))
        let copies = try context.fetch(FetchDescriptor<StoredJobPosting>(predicate: #Predicate { $0.id == id }))
        guard let withAnalysis = copies.filter({ $0.analysis != nil }).max(by: { $0.capturedAt < $1.capturedAt })
        else { return nil }
        return PostingCapture.capture(from: withAnalysis, appliedOrTracked: copies.contains(where: \.isTracked))
    }

    /// Removes a posting from the history, every copy of it. Its reminder, if any, stays in the
    /// Reminders app, which belongs to the user.
    public static func delete(id: String, at url: URL) throws {
        let context = ModelContext(try container(at: url))
        for copy in try context.fetch(FetchDescriptor<StoredJobPosting>(predicate: #Predicate { $0.id == id })) {
            context.delete(copy)
        }
        try context.save()
    }

    /// One posting by id, for a caller that needs its deadline before scheduling anything.
    public static func snapshot(id: String, at url: URL) throws -> PostingSnapshot? {
        let context = ModelContext(try container(at: url))
        let copies = try context.fetch(FetchDescriptor<StoredJobPosting>(predicate: #Predicate { $0.id == id }))
        return copies.isEmpty ? nil : merged(copies)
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
