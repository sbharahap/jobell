import Foundation

/// The `normalizeSkill` tool (brief 5), plus the query expansion it makes possible.
///
/// Two jobs, both deterministic, neither of which calls a model:
///
/// 1. **Normalise.** "PyTorch", "pytorch" and "Torch" are one skill. Without this, matching fails
///    for reasons that have nothing to do with the model's ability (brief 5).
/// 2. **Expand.** A posting asks for "computer vision"; the evidence says "YOLOv8" and "U2-Net"
///    and never uses the phrase. Measured on the first labelled queries, this was the dominant
///    failure: queries naming a tool scored 1.0 while queries naming a concept needed rank 43.
///    BM25 cannot bridge that on its own and the dense vectors were too flat to do it either.
///
/// Expansion widens the *search*, never the claim. A chunk still has to contain the skill for
/// the evidence validator to accept it (brief 6), so a broader search cannot manufacture a
/// qualification the user does not have.
public struct SkillVocabulary: Sendable {
    public struct Entry: Sendable {
        public let canonical: String
        /// Different spellings of the same thing.
        public let aliases: [String]
        /// More specific things that count as evidence for this one. Deliberately one-way:
        /// PyTorch is evidence of deep learning, but "deep learning" is not evidence of PyTorch.
        public let narrower: [String]

        public init(canonical: String, aliases: [String] = [], narrower: [String] = []) {
            self.canonical = canonical
            self.aliases = aliases
            self.narrower = narrower
        }
    }

    public let entries: [Entry]
    private let byTerm: [String: Entry]

    public init(entries: [Entry] = SkillVocabulary.seed) {
        self.entries = entries
        var index: [String: Entry] = [:]
        for entry in entries {
            for term in [entry.canonical] + entry.aliases {
                index[SkillVocabulary.normalizeKey(term)] = entry
            }
        }
        byTerm = index
    }

    /// Canonical name for a written skill, or the input trimmed if it is unknown. An unknown
    /// skill is passed through rather than dropped: the vocabulary is incomplete by nature and
    /// silently discarding a real skill would be worse than not normalising it.
    public func canonical(for written: String) -> String {
        byTerm[SkillVocabulary.normalizeKey(written)]?.canonical
            ?? written.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extra keyword terms to search for alongside a query.
    ///
    /// Only narrower terms are added, and only for concepts the query actually names. The
    /// original query text is left untouched for the semantic side: stuffing a dozen technology
    /// names into the text that gets embedded blurs the vector rather than sharpening it.
    public func expansionTerms(for query: String) -> [String] {
        let haystack = " " + SkillVocabulary.normalizeKey(query) + " "
        var terms: Set<String> = []
        for entry in entries {
            let names = [entry.canonical] + entry.aliases
            let mentioned = names.contains { haystack.contains(" " + SkillVocabulary.normalizeKey($0) + " ") }
            guard mentioned else { continue }
            terms.formUnion(entry.narrower)
            // Spelling variants help too: a posting writing "Postgres" should still reach a
            // document writing "PostgreSQL".
            terms.formUnion(names)
        }
        let original = Set(BM25Index.tokenize(query))
        return terms.filter { !original.contains(SkillVocabulary.normalizeKey($0)) }.sorted()
    }

    static func normalizeKey(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
