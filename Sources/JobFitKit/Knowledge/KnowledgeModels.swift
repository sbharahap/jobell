import Foundation
import SwiftData

/// What kind of document this is (brief 3).
public enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case resume, project, transcript, certificate, other
}

/// A document the user added. The original file is never modified (brief 0.5); this holds a
/// copy of its text for retrieval.
/// CloudKit shapes these models (brief 18): no unique constraints, a default for every value, and
/// optional relationships. Uniqueness is kept by the reads and by `KnowledgeStore.mergeDuplicates`
/// instead, since two devices can each create the same record before either has synced.
@Model
public final class StoredDocument {
    public var id: String = ""
    public var kind: DocumentKind = DocumentKind.other
    public var filename: String = ""
    public var addedAt: Date = Date()
    public var rawText: String = ""

    @Relationship(deleteRule: .cascade, inverse: \StoredChunk.document)
    public var chunks: [StoredChunk]? = []

    public init(id: String, kind: DocumentKind, filename: String, addedAt: Date, rawText: String) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.addedAt = addedAt
        self.rawText = rawText
    }
}

/// A passage of a document, cut at a semantic boundary (brief 10).
///
/// The id is what every skill claim must point at (brief 6), so it has to be stable and
/// meaningful on its own: a claim citing `resume#projects#2` can be checked by a human.
@Model
public final class StoredChunk {
    public var id: String = ""
    public var text: String = ""
    public var sectionLabel: String = ""
    public var order: Int = 0
    public var pageNumber: Int?
    public var embedding: [Float] = []
    public var document: StoredDocument?

    public init(
        id: String,
        text: String,
        sectionLabel: String,
        order: Int,
        pageNumber: Int? = nil,
        embedding: [Float] = [],
        document: StoredDocument? = nil
    ) {
        self.id = id
        self.text = text
        self.sectionLabel = sectionLabel
        self.order = order
        self.pageNumber = pageNumber
        self.embedding = embedding
        self.document = document
    }
}
