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

        /// Words that travel with the skill but do not demonstrate it. "model", "training" and
        /// "pipeline" appear beside machine learning work and also beside a hundred other
        /// things, so they widen a search usefully and prove nothing. Kept out of the evidence
        /// check, because a validator that accepts them accepts almost any chunk and stops
        /// being a safety net (brief 6).
        public let related: [String]

        public init(
            canonical: String,
            aliases: [String] = [],
            narrower: [String] = [],
            related: [String] = []
        ) {
            self.canonical = canonical
            self.aliases = aliases
            self.narrower = narrower
            self.related = related
        }

        /// Terms whose presence in a chunk supports a claim of this skill.
        var evidenceTerms: [String] { [canonical] + aliases + narrower }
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
            terms.formUnion(entry.related)
            // Spelling variants help too: a posting writing "Postgres" should still reach a
            // document writing "PostgreSQL".
            terms.formUnion(names)
        }
        let original = Set(BM25Index.tokenize(query))
        return terms.filter { !original.contains(SkillVocabulary.normalizeKey($0)) }.sorted()
    }

    /// Whether a chunk supports a claim of this skill, used by the evidence validator (brief 6).
    ///
    /// Matches the skill itself, its spellings, and anything strictly more specific: a chunk
    /// naming YOLOv8 does support a claim of computer vision. It does not match the generic
    /// words that merely travel alongside.
    public func chunkSupports(skill: String, chunkText: String) -> Bool {
        let haystack = " " + SkillVocabulary.normalizeKey(chunkText) + " "
        let terms = evidenceTerms(for: skill)
        return terms.contains { term in
            let needle = SkillVocabulary.normalizeKey(term)
            return !needle.isEmpty && haystack.contains(" " + needle + " ")
        }
    }

    /// Terms that would demonstrate this requirement.
    ///
    /// Postings do not write bare skill names. They write "Led a team of engineers" and
    /// "Experience with PyTorch", so an exact-key lookup finds nothing and the validator falls
    /// back to hunting for that whole phrase in a chunk, which never appears. It then downgrades
    /// a sound claim for a reason that has nothing to do with the evidence. So an entry matches
    /// when its name occurs anywhere inside the requirement.
    func evidenceTerms(for skill: String) -> [String] {
        let phrase = " " + SkillVocabulary.normalizeKey(skill) + " "
        var terms = [skill]
        for entry in entries {
            let names = [entry.canonical] + entry.aliases
            let mentioned = names.contains { phrase.contains(" " + SkillVocabulary.normalizeKey($0) + " ") }
            if mentioned { terms.append(contentsOf: entry.evidenceTerms) }
        }
        return terms
    }

    /// Every skill term the text names, whatever its case: canonical names, aliases and the
    /// narrower terms that count as evidence. Matched as whole words after stemming.
    ///
    /// Case matters because the tailoring validator used to find skills by capital letters, and
    /// the OS27 model writes them in lower case mid-sentence: "enabling agile development" went
    /// out to a resume whose documents never mention Agile (Set C, 2026-09-28).
    public func termsMentioned(in text: String) -> [String] {
        let haystack = " " + Self.normalizeKey(text) + " "
        var found: [String] = []
        for entry in entries {
            for term in entry.evidenceTerms {
                let key = Self.normalizeKey(term)
                if !key.isEmpty, haystack.contains(" " + key + " "), !found.contains(term) {
                    found.append(term)
                }
            }
        }
        return found
    }

    static func normalizeKey(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map(stem)
            .joined(separator: " ")
    }

    /// Crude suffix stripping, applied to both sides of every comparison.
    ///
    /// A resume says "managing team workloads" where the vocabulary says "managed a team", and
    /// without this the validator downgrades a sound claim because of a verb tense. The
    /// alternative is adding every inflection of every term by hand, which never finishes.
    /// Short words are left alone so "led" and "was" survive intact.
    static func stem(_ word: String) -> String {
        guard word.count > 4 else { return word }
        for suffix in ["ing", "ed", "es", "s"] where word.hasSuffix(suffix) {
            let trimmed = String(word.dropLast(suffix.count))
            guard trimmed.count >= 3 else { continue }
            // "running" -> "run", "managed" -> "manag": doubled endings are collapsed so both
            // sides land on the same form.
            if let last = trimmed.last, let prior = trimmed.dropLast().last, last == prior,
               !"lsz".contains(last) {
                return String(trimmed.dropLast())
            }
            return trimmed
        }
        return word
    }
}
