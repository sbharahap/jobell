import Foundation

/// Drops requirements the posting does not contain (brief 0.1).
///
/// The prompt already asks the model not to add skills the posting never mentions, and set B
/// measured what such a request is worth: it claimed evidence for 48 of 48 skills the documents
/// did not contain. Asking is not a guarantee, so this checks.
///
/// Measured failure this exists for: a Pinterest ML posting came back with requiredSkills
/// ["Go", "Kubernetes", "machine learning"]. The page never says Kubernetes. Both would have
/// gone on to steer resume tailoring toward skills the job never asked for, and every existing
/// check passed them - `listConfidence` labelled the list and kept every entry in it.
public enum RequirementGrounding {
    public struct Result: Sendable {
        public let kept: [String]
        /// Named, not counted. A dropped requirement is worth showing: it is either the model
        /// inventing, or the posting being read badly, and both are things the user can judge.
        public let dropped: [String]
    }

    /// A requirement is kept when its words occur close together in the posting.
    ///
    /// Not contiguous, and not scattered either. Requiring an exact run of tokens dropped real
    /// requirements: measured over 25 postings, "report defects" was thrown away because the
    /// posting says "report any defects", and so were "maintain the appropriate records" and
    /// "Port Macquarie market knowledge", every word of each present. Allowing loose words
    /// anywhere would readmit the failure this exists to stop, since a long page contains most
    /// vocabulary somewhere. A short window does both jobs.
    public static func keep(_ requirements: [String], in source: String) -> Result {
        let haystack = tokens(of: source)
        var kept: [String] = []
        var dropped: [String] = []

        for requirement in requirements {
            let needle = tokens(of: requirement)
            if !needle.isEmpty, contains(haystack, needle) {
                kept.append(requirement)
            } else {
                dropped.append(requirement)
            }
        }
        return Result(kept: kept, dropped: dropped)
    }

    /// Stemmed on both sides, using the same suffix stripping the skill vocabulary already
    /// applies. Measured: "report defects" was dropped from a posting that says "reporting
    /// defects", which is a verb tense, not an invention.
    private static func tokens(of text: String) -> [String] {
        SourceGrounding.normalize(text)
            .split(separator: " ")
            .map { fold(String($0)) }
    }

    /// `SkillVocabulary.stem` alone leaves "managing" as "manag" and "manage" as "manage", so a
    /// posting saying one and a requirement saying the other still failed to match. The trailing
    /// vowel is dropped here rather than inside the shared stemmer, because that stemmer is what
    /// the measured set B and set C results rest on and widening it would move those baselines
    /// for a reason that has nothing to do with them.
    private static func fold(_ word: String) -> String {
        let stemmed = SkillVocabulary.stem(word)
        guard stemmed.count > 4, stemmed.hasSuffix("e") else { return stemmed }
        return String(stemmed.dropLast())
    }

    /// How many extra words may sit between a requirement's own words. Enough for the articles
    /// and conjunctions a posting writes and a summary drops ("report any defects"), not enough
    /// to join two unrelated sentences.
    private static let slack = 4

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        if needle.count == 1 { return haystack.contains(needle[0]) }

        let window = needle.count + Self.slack
        let wanted = Set(needle)
        guard window <= haystack.count else { return Set(haystack).isSuperset(of: wanted) }

        for start in 0...(haystack.count - window) {
            if Set(haystack[start..<(start + window)]).isSuperset(of: wanted) { return true }
        }
        return false
    }
}
