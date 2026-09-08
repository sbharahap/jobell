import Foundation
import SwiftData

/// Local store for the user's documents and their chunks (brief 2.1).
///
/// On device only. Nothing here is uploaded, and iCloud sync stays out of this phase: it would
/// change the privacy claim in brief 0.4 from "never leaves the device" to "never leaves your
/// iCloud", which is a different sentence and needs to be said in the UI before it is true.
@MainActor
public final class KnowledgeStore {
    public let container: ModelContainer
    public let context: ModelContext

    public init(url: URL) throws {
        container = try ModelContainer(
            for: StoredDocument.self, StoredChunk.self,
            configurations: ModelConfiguration(url: url)
        )
        context = ModelContext(container)
    }

    /// One location for the app and the command line both.
    ///
    /// They had drifted apart, the CLI writing into the project folder and the app reading
    /// Application Support, which would have left the app with no documents while every eval
    /// number said the index was fine. Whatever the harness measures has to be the same store
    /// the app opens, or the numbers describe something nobody uses.
    ///
    /// `JOBFIT_STORE` overrides it, for tests that need a scratch database.
    public static func defaultURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["JOBFIT_STORE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JobFit", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("knowledge.store")
    }

    public func documents() throws -> [StoredDocument] {
        try context.fetch(FetchDescriptor<StoredDocument>())
    }

    public func chunks() throws -> [StoredChunk] {
        try context.fetch(FetchDescriptor<StoredChunk>(sortBy: [SortDescriptor(\.id)]))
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
