import Foundation

/// Keyword scoring over the chunks (brief 8, phase 2).
///
/// This carries the weight the embedding cannot. A specific technology name is the exact case
/// where dense vectors are weakest and exact matching is strongest: "FastAPI" and "Flask" sit
/// close together in embedding space and are not interchangeable on a resume. BM25 also gives a
/// rare term like "U2-Net" its due through inverse document frequency, which a mean-pooled
/// vector cannot.
public struct BM25Index: Sendable {
    /// Standard defaults. k1 controls how fast term frequency saturates, b how strongly length
    /// is normalised.
    static let k1: Double = 1.2
    static let b: Double = 0.75

    private let documentTokens: [[String]]
    private let documentLengths: [Double]
    private let averageLength: Double
    private let documentFrequency: [String: Int]
    private let count: Int

    public init(documents: [String]) {
        let tokenised = documents.map { BM25Index.tokenize($0) }
        documentTokens = tokenised
        documentLengths = tokenised.map { Double($0.count) }
        count = tokenised.count
        averageLength = documentLengths.isEmpty
            ? 0
            : documentLengths.reduce(0, +) / Double(documentLengths.count)

        var frequency: [String: Int] = [:]
        for tokens in tokenised {
            for term in Set(tokens) { frequency[term, default: 0] += 1 }
        }
        documentFrequency = frequency
    }

    public func scores(for query: String) -> [Double] {
        let terms = BM25Index.tokenize(query)
        guard count > 0, averageLength > 0 else { return Array(repeating: 0, count: count) }

        var results = [Double](repeating: 0, count: count)
        for (index, tokens) in documentTokens.enumerated() {
            var counts: [String: Int] = [:]
            for token in tokens { counts[token, default: 0] += 1 }

            var score = 0.0
            for term in terms {
                guard let termFrequency = counts[term], termFrequency > 0 else { continue }
                let df = Double(documentFrequency[term] ?? 0)
                // Robertson-Sparck Jones idf, always positive so a term present in every
                // document contributes nothing rather than a negative score.
                let idf = log(1 + (Double(count) - df + 0.5) / (df + 0.5))
                let tf = Double(termFrequency)
                let norm = tf + BM25Index.k1 * (1 - BM25Index.b + BM25Index.b * documentLengths[index] / averageLength)
                score += idf * (tf * (BM25Index.k1 + 1)) / norm
            }
            results[index] = score
        }
        return results
    }

    /// Splits on non-alphanumerics but keeps the inner punctuation of technology names, so
    /// "U2-Net", "Llama-3.2-3B" and "scikit-learn" survive as single terms instead of being
    /// shredded into pieces that match everything.
    static func tokenize(_ text: String) -> [String] {
        var terms: [String] = []
        var current = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if character == "-" || character == "." || character == "+" || character == "#" {
                // Kept only between alphanumerics, never at an edge.
                if !current.isEmpty { current.append(character) }
            } else {
                if !current.isEmpty { terms.append(current); current = "" }
            }
        }
        if !current.isEmpty { terms.append(current) }
        return terms.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-.+#")) }
            .filter { !$0.isEmpty }
    }
}
