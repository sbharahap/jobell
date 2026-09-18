import Accelerate
import Foundation
import NaturalLanguage

public enum EmbeddingError: Error, LocalizedError {
    case modelUnavailable
    case assetsMissing

    public var errorDescription: String? {
        switch self {
        case .modelUnavailable:
            return "No contextual embedding model is available for English on this device."
        case .assetsMissing:
            return "The embedding model needs to download its assets before documents can be indexed."
        }
    }
}

/// Turns a chunk into one vector using `NLContextualEmbedding` (brief 2.1).
///
/// The model is contextual and returns one vector per token, so the vectors are mean pooled into
/// a single chunk vector. Two properties of it shape everything downstream and are worth stating
/// plainly rather than discovering later:
///
/// - It truncates at 256 tokens. Anything past that is dropped without warning, which is why
///   `SemanticChunker` keeps a word budget. `truncatedChunks` counts what still overflows.
/// - It is a BERT-style encoder, not a model trained for sentence similarity. Mean-pooled
///   vectors of this kind sit close together: in a five-chunk trial the right answer beat an
///   unrelated chunk by as little as 0.011 cosine. That is the reason `HybridSearch` leans on
///   BM25 as well, and the reason brief 2.1 keeps a stronger embedding as a measured upgrade.
public final class ContextualEmbedder: @unchecked Sendable {
    private let model: NLContextualEmbedding
    public private(set) var truncatedChunks = 0

    public var dimension: Int { model.dimension }
    public var maximumTokens: Int { model.maximumSequenceLength }

    public init() throws {
        guard let model = NLContextualEmbedding(language: .english) else {
            throw EmbeddingError.modelUnavailable
        }
        self.model = model
    }

    public func prepare() async throws {
        if !model.hasAvailableAssets {
            _ = try await model.requestAssets()
        }
        try model.load()
    }

    /// Mean pooling over token vectors, then L2 normalisation so cosine similarity is a plain
    /// dot product at search time.
    public func embed(_ text: String) throws -> [Float] {
        let result = try model.embeddingResult(for: text, language: .english)
        var sum = [Float](repeating: 0, count: model.dimension)
        var tokens = 0

        result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
            vDSP.add(sum, vector.map(Float.init), result: &sum)
            tokens += 1
            return true
        }
        guard tokens > 0 else { return sum }
        if tokens >= model.maximumSequenceLength { truncatedChunks += 1 }

        var mean = vDSP.divide(sum, Float(tokens))
        let norm = sqrt(vDSP.sum(vDSP.multiply(mean, mean)))
        if norm > 0 { mean = vDSP.divide(mean, norm) }
        return mean
    }

    /// How many tokens this text actually costs, so the chunk budget can be set from measurement
    /// rather than from a guess about words per token.
    public func tokenCount(_ text: String) throws -> Int {
        let result = try model.embeddingResult(for: text, language: .english)
        var tokens = 0
        result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { _, _ in
            tokens += 1
            return true
        }
        return tokens
    }

    /// Both vectors are already normalised, so this is cosine similarity.
    public static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return vDSP.sum(vDSP.multiply(a, b))
    }
}
