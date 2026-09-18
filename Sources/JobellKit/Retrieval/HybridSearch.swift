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
    /// Swept against the labelled queries rather than argued for. Either side alone is worse
    /// than both together: with expansion on, keywords only reach 0.561 at recall@5 and vectors
    /// only 0.437, against 0.673 here. Neighbouring values hold up (0.625 at 0.65, 0.660 at
    /// 0.75), so this is a plateau rather than a spike, which on 13 queries would be fitting the
    /// sample rather than the problem.
    public var semanticWeight: Double

    /// Widens the keyword side so a query naming a concept can reach evidence that names a tool.
    public var vocabulary: SkillVocabulary

    public init(semanticWeight: Double = 0.7, vocabulary: SkillVocabulary = SkillVocabulary()) {
        self.semanticWeight = semanticWeight
        self.vocabulary = vocabulary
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

        // Expansion applies to the keyword side only. The semantic side keeps the original
        // wording, because padding the text that gets embedded with a dozen technology names
        // blurs the vector instead of sharpening it.
        let expanded = ([query] + vocabulary.expansionTerms(for: query)).joined(separator: " ")
        let keyword = BM25Index(documents: candidates.map(\.text)).scores(for: expanded)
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
