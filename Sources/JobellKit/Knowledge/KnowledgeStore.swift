import Foundation
import OSLog
import SwiftData

/// Local store for the user's documents and their chunks (brief 2.1).
///
/// On device by default. When the user turns sync on, the app mirrors it to their private iCloud
/// database (brief 0.4, 18); nothing reaches any other server.
@MainActor
public final class KnowledgeStore {
    public let container: ModelContainer
    public let context: ModelContext

    public init(url: URL) throws {
        container = try SharedContainer.container(at: url)
        context = ModelContext(container)
    }

    /// One location for the app and the command line both.
    ///
    /// They had drifted apart, the CLI writing into the project folder and the app reading
    /// Application Support, which would have left the app with no documents while every eval
    /// number said the index was fine. Whatever the harness measures has to be the same store
    /// the app opens, or the numbers describe something nobody uses.
    ///
    /// `JOBELL_STORE` overrides it, for tests that need a scratch database.
    /// `nonisolated` because the widget and the intent resolve it from their own processes,
    /// which have no reason to adopt the app's main-actor isolation just to build a path.
    public nonisolated static func defaultURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["JOBELL_STORE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // The widget runs in its own process and cannot see the app's container, so the store
        // lives in the shared group when one is available (brief 17). Falling back to
        // Application Support keeps the command line tools working outside the app.
        let groupBase = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent("Library/Application Support/Jobell", isDirectory: true)

        let appSupportBase = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jobell", isDirectory: true)

        let isGroupAccessible: Bool = {
            guard let groupBase else { return false }
            let probe = groupBase.appendingPathComponent(".access-check")
            do {
                try FileManager.default.createDirectory(at: groupBase, withIntermediateDirectories: true)
                try Data().write(to: probe)
                try FileManager.default.removeItem(at: probe)
                return true
            } catch {
                return false
            }
        }()

        let base: URL
        if isGroupAccessible, let groupBase {
            base = groupBase
        } else {
            try? FileManager.default.createDirectory(at: appSupportBase, withIntermediateDirectories: true)
            base = appSupportBase
        }
        return base.appendingPathComponent("knowledge.store")
    }

    /// Stores written by earlier versions, newest shape first.
    ///
    /// The app was called JobFit until 2026-09-18. Renaming it changed the bundle identifier, so
    /// the app group container changed with it and everything the user had indexed was suddenly
    /// somewhere the app no longer looked. Both apps still hold the old group in their
    /// entitlements so this can read it.
    public nonisolated static func legacyURLs() -> [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return [
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: previousAppGroupIdentifier)?
                .appendingPathComponent("Library/Application Support/JobFit/knowledge.store"),
            support.appendingPathComponent("JobFit/knowledge.store"),
            support.appendingPathComponent("Jobell/knowledge.store"),
        ].compactMap { $0 }
    }

    /// Brings documents over from a store written before the app group existed.
    ///
    /// Called explicitly at startup rather than from `defaultURL()`. A getter that copies files
    /// is surprising, and it also raced: opening the store creates an empty one, so a
    /// "destination missing" check had already stopped being true by the time it was consulted.
    /// Deciding on row counts instead cannot race, since an empty database stays empty until
    /// something is actually indexed.
    @discardableResult
    public func importLegacyStoreIfEmpty() -> Int {
        // Only into an empty store, so a later run never copies over what the user has now.
        guard (try? chunks().isEmpty) == true, (try? postings().isEmpty) == true else { return 0 }
        let mine = container.configurations.first?.url
        let log = Logger(subsystem: "com.sbharahap.Jobell", category: "flow")
        for legacy in Self.legacyURLs() where legacy != mine {
            log.info("legacy: checking \(legacy.path, privacy: .public) exists=\(FileManager.default.fileExists(atPath: legacy.path), privacy: .public)")
            guard FileManager.default.fileExists(atPath: legacy.path) else { continue }
            let moved = importStore(at: legacy)
            if moved > 0 { return moved }
        }
        return 0
    }

    /// Copies one older store's contents in: documents with their passages, and the postings with
    /// their analysis, so a rename does not lose what the user captured.
    private func importStore(at legacy: URL) -> Int {
        guard let old = try? ModelContainer(
            for: StoredDocument.self, StoredChunk.self, StoredJobPosting.self,
            configurations: ModelConfiguration(url: legacy)
        ) else { return 0 }

        let source = ModelContext(old)
        var moved = 0
        for document in (try? source.fetch(FetchDescriptor<StoredDocument>())) ?? [] {
            let copy = StoredDocument(
                id: document.id, kind: document.kind, filename: document.filename,
                addedAt: document.addedAt, rawText: document.rawText)
            let chunks = (document.chunks ?? []).map {
                StoredChunk(
                    id: $0.id, text: $0.text, sectionLabel: $0.sectionLabel, order: $0.order,
                    pageNumber: $0.pageNumber, embedding: $0.embedding)
            }
            try? insert(document: copy, chunks: chunks)
            moved += chunks.count
        }
        for posting in (try? source.fetch(FetchDescriptor<StoredJobPosting>())) ?? [] {
            context.insert(StoredJobPosting(
                id: posting.id, source: posting.source, capturedAt: posting.capturedAt,
                title: posting.title, company: posting.company, applyDeadline: posting.applyDeadline,
                applyURL: posting.applyURL, eligibilityOutcome: posting.eligibilityOutcome,
                tier: posting.tier, appliedAt: posting.appliedAt, reminderID: posting.reminderID,
                isTracked: posting.isTracked, postingText: posting.postingText,
                analysis: posting.analysis, capturedOn: posting.capturedOn))
            moved += 1
        }
        try? context.save()
        return moved
    }

    public func postings() throws -> [StoredJobPosting] {
        try context.fetch(FetchDescriptor<StoredJobPosting>())
    }

    /// Shared between the app and the widget. The team prefix is part of the identifier on
    /// Apple platforms, so this only resolves inside a signed app.
    /// iOS requires an app group to begin with "group."; macOS accepts the team-prefixed form this
    /// app first shipped with, and changing it there would strand the store already in it. Each
    /// device keeps its own store either way; iCloud sync, when the user turns it on, is what
    /// joins them (brief 18).
    #if os(macOS)
    public nonisolated static let appGroupIdentifier = "2R786KVV88.group.com.sbharahap.Jobell"
    /// The group this app used when it was called JobFit, kept in the entitlements so what the
    /// user indexed then can be read once and brought over.
    public nonisolated static let previousAppGroupIdentifier = "2R786KVV88.group.com.sbharahap.JobFit"
    #else
    public nonisolated static let appGroupIdentifier = "group.com.sbharahap.Jobell"
    public nonisolated static let previousAppGroupIdentifier = "group.com.sbharahap.JobFit"
    #endif

    /// Postings the user has not applied to yet, soonest deadline first, then the ones with no
    /// deadline. This is exactly the widget's list (brief 17).
    public func unappliedPostings() throws -> [StoredJobPosting] {
        let all = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.appliedAt == nil && $0.isTracked }))
        return all.sorted { left, right in
            switch (left.deadlineDate, right.deadlineDate) {
            case let (l?, r?): return l < r
            // A posting with a deadline comes first; one without is not urgent, it is undated.
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return left.capturedAt > right.capturedAt
            }
        }
    }

    public func markApplied(id: String, at date: Date = Date()) throws {
        let matches = try context.fetch(FetchDescriptor<StoredJobPosting>(
            predicate: #Predicate { $0.id == id }))
        for posting in matches { posting.appliedAt = date }
        try context.save()
    }

    /// One per id. A synced store can hold the same document twice, indexed on two devices.
    public func documents() throws -> [StoredDocument] {
        Self.firstPerID(try context.fetch(FetchDescriptor<StoredDocument>(sortBy: [SortDescriptor(\.addedAt, order: .reverse)])), id: \.id)
    }

    /// One per id, so a resume indexed on both devices does not cite every passage twice.
    public func chunks() throws -> [StoredChunk] {
        Self.firstPerID(try context.fetch(FetchDescriptor<StoredChunk>(sortBy: [SortDescriptor(\.id)])), id: \.id)
    }

    nonisolated static func firstPerID<T>(_ items: [T], id: (T) -> String) -> [T] {
        var seen = Set<String>()
        return items.filter { seen.insert(id($0)).inserted }
    }

    /// Deletes the extra rows sync leaves behind, keeping what any copy knew.
    ///
    /// A posting keeps the earliest applied date and any reminder from its copies, so marking it
    /// applied on one device is never undone by a stale copy from the other. A document keeps the
    /// copy with the most passages, and a passage keeps the copy attached to that document.
    /// Returns how many rows were deleted directly.
    @discardableResult
    public func mergeDuplicates() throws -> Int {
        var removed = 0

        let postings = try context.fetch(FetchDescriptor<StoredJobPosting>())
        for copies in Dictionary(grouping: postings, by: \.id).values where copies.count > 1 {
            let keep = copies.max { ($0.appliedAt == nil ? 0 : 1, $0.capturedAt) < ($1.appliedAt == nil ? 0 : 1, $1.capturedAt) }!
            keep.appliedAt = copies.compactMap(\.appliedAt).min()
            keep.reminderID = keep.reminderID ?? copies.compactMap(\.reminderID).first
            keep.isTracked = copies.contains(where: \.isTracked)
            if keep.analysis == nil, let analysed = copies.first(where: { $0.analysis != nil }) {
                keep.analysis = analysed.analysis
                keep.postingText = analysed.postingText
            }
            for copy in copies where copy !== keep { context.delete(copy); removed += 1 }
        }

        let documents = try context.fetch(FetchDescriptor<StoredDocument>())
        var keptDocuments: [String: StoredDocument] = [:]
        for copies in Dictionary(grouping: documents, by: \.id).values {
            let keep = copies.max { (($0.chunks?.count ?? 0), $0.addedAt) < (($1.chunks?.count ?? 0), $1.addedAt) }!
            keptDocuments[keep.id] = keep
            for copy in copies where copy !== keep { context.delete(copy); removed += 1 }
        }

        let chunks = try context.fetch(FetchDescriptor<StoredChunk>())
        for copies in Dictionary(grouping: chunks, by: \.id).values where copies.count > 1 {
            let owner = copies.first.flatMap { $0.document?.id }.flatMap { keptDocuments[$0] }
            let keep = copies.first { $0.document === owner } ?? copies[0]
            for copy in copies where copy !== keep && !copy.isDeleted { context.delete(copy); removed += 1 }
        }

        try context.save()
        return removed
    }

    public func removeDocument(id: String) throws {
        let existing = try context.fetch(
            FetchDescriptor<StoredDocument>(predicate: #Predicate { $0.id == id })
        )
        for document in existing { context.delete(document) }
        try context.save()
    }

    /// Replaces any previous version of the same file, so re-running ingestion after editing a
    /// document does not leave stale chunks behind that would still be cited as evidence.
    public func insert(document: StoredDocument, chunks: [StoredChunk]) throws {
        try removeDocument(id: document.id)
        context.insert(document)
        for chunk in chunks {
            chunk.document = document
            context.insert(chunk)
        }
        try context.save()
    }

    public func candidates() throws -> [HybridSearch.Candidate] {
        try chunks().compactMap { chunk in
            guard !chunk.embedding.isEmpty else { return nil }
            return HybridSearch.Candidate(
                chunkID: chunk.id,
                documentFilename: chunk.document?.filename ?? "unknown",
                sectionLabel: chunk.sectionLabel,
                pageNumber: chunk.pageNumber,
                text: chunk.text,
                embedding: chunk.embedding
            )
        }
    }
}
