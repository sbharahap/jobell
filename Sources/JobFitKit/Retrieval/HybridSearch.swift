import Foundation

/// One retrieved chunk, with everything a human needs to check it (brief 6).
public struct EvidenceHit: Sendable, Codable {
    public let chunkID: String
    public let documentFilename: String
    public let sectionLabel: String
    public let pageNumber: Int?
    public let text: String
    public let score: Double
    public let semanticScore: Double
    public let keywordScore: Double
}

/// The `searchEvidence` tool (brief 5). Deterministic: it ranks and returns chunks, and never
/// calls a language model.
///
/// Two rankings are combined rather than one, because each fails where the other holds. Dense
/// vectors catch "deep learning experience" matching a chunk that says PyTorch and never says
/// those words; BM25 catches "FastAPI" being FastAPI and not Flask. Measured on this device the
/// dense side is weak, with correct answers beating unrelated chunks by hundredths of a point,
/// so dropping BM25 would be a real loss.
public struct HybridSearch: Sendable {
    /// Weight on the semantic side. The keyword side takes the remainder.
    ///
    /// Tilted towards keywords deliberately: mean-pooled NLContextualEmbedding separates
    /// related from unrelated text by very little, so weighting it higher mostly amplifies
    /// noise. This is the first number to revisit if Recall@5 disappoints, before reaching for
    /// a different embedding model.
    public var semanticWeight: Double

    public init(semanticWeight: Double = 0.4) {
        self.semanticWeight = semanticWeight
    }

    public struct Candidate: Sendable {
        public let chunkID: String
        public let documentFilename: String
        public let sectionLabel: String
        public let pageNumber: Int?
        public let text: String
        public let embedding: [Float]

        public init(
            chunkID: String, documentFilename: String, sectionLabel: String,
            pageNumber: Int?, text: String, embedding: [Float]
        ) {
            self.chunkID = chunkID
            self.documentFilename = documentFilename
            self.sectionLabel = sectionLabel
            self.pageNumber = pageNumber
            self.text = text
            self.embedding = embedding
        }
    }

    public func search(
        query: String,
        queryEmbedding: [Float],
        in candidates: [Candidate],
        limit: Int = 5
    ) -> [EvidenceHit] {
        guard !candidates.isEmpty else { return [] }

        let keyword = BM25Index(documents: candidates.map(\.text)).scores(for: query)
        let semantic = candidates.map {
            Double(ContextualEmbedder.similarity(queryEmbedding, $0.embedding))
        }

        // The two scores live on different scales: BM25 is unbounded and cosine sits in a narrow
        // band. Normalising each to its own range across this result set is what makes a single
        // weighted sum meaningful.
        let normalisedKeyword = Self.normalise(keyword)
        let normalisedSemantic = Self.normalise(semantic)

        return candidates.indices
            .map { index -> EvidenceHit in
                let combined = semanticWeight * normalisedSemantic[index]
                    + (1 - semanticWeight) * normalisedKeyword[index]
                return EvidenceHit(
                    chunkID: candidates[index].chunkID,
                    documentFilename: candidates[index].documentFilename,
                    sectionLabel: candidates[index].sectionLabel,
                    pageNumber: candidates[index].pageNumber,
                    text: candidates[index].text,
                    score: combined,
                    semanticScore: semantic[index],
                    keywordScore: keyword[index]
                )
            }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }

    /// Min-max to [0, 1]. A flat set of scores becomes all zeros rather than dividing by zero,
    /// which is the honest answer: nothing distinguished anything.
    static func normalise(_ values: [Double]) -> [Double] {
        guard let low = values.min(), let high = values.max(), high > low else {
            return Array(repeating: 0, count: values.count)
        }
        return values.map { ($0 - low) / (high - low) }
    }
}
