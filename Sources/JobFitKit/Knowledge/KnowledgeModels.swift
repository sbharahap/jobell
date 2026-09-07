import Foundation
import SwiftData

/// What kind of document this is (brief 3).
public enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case resume, project, transcript, certificate, other
}

/// A document the user added. The original file is never modified (brief 0.5); this holds a
/// copy of its text for retrieval.
@Model
public final class StoredDocument {
    @Attribute(.unique) public var id: String
    public var kind: DocumentKind
    public var filename: String
    public var addedAt: Date
    public var rawText: String

    @Relationship(deleteRule: .cascade, inverse: \StoredChunk.document)
    public var chunks: [StoredChunk] = []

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
    @Attribute(.unique) public var id: String
    public var text: String
    /// Which part of the document this came from, e.g. "PROJECTS" or "OPTENSE".
    /// Shown next to evidence so the user can see where a claim comes from.
    public var sectionLabel: String
    /// Position in the document, for ordering and for showing neighbouring context.
    public var order: Int
    /// Page it came from, so evidence can be cited precisely enough to find by hand.
    public var pageNumber: Int?
    /// Mean-pooled contextual embedding. Empty until the chunk is embedded.
    public var embedding: [Float]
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
