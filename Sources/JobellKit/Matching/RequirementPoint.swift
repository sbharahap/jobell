import Foundation

/// One requirement point from a posting, and whether code can check it (option A, 2026-09-13).
///
/// The user's question that produced this: a validator matching words would call a requirement
/// unproven whenever the resume says the same thing differently. Measured, it did - "Track record
/// of scalable, reliable full-stack solutions" was downgraded against a line describing an API
/// serving 2 million requests a day at 99.9% uptime. So points are split by what can be checked:
/// a point naming a technology or a vocabulary concept is checked in code as before, and a point
/// naming neither is shown to the user with the passages found for it, never called a gap.
public struct RequirementPoint: Sendable, Hashable {
    public let text: String
    /// Extracted names that occur in this point as whole words.
    public let named: [String]
    public let isPreferred: Bool
    /// True when code has something to match: a named technology, or a concept the skill
    /// vocabulary has evidence terms for.
    public let isCheckable: Bool

    public init(text: String, named: [String], isPreferred: Bool, isCheckable: Bool) {
        self.text = text
        self.named = named
        self.isPreferred = isPreferred
        self.isCheckable = isCheckable
    }

    public static func link(
        _ points: [String],
        names: [String],
        preferred: Bool,
        vocabulary: SkillVocabulary = SkillVocabulary()
    ) -> [RequirementPoint] {
        points.map { point in
            // The same whole-word, stemmed matching the posting grounding uses, so "Go" is never
            // read into "Google" or "going".
            let named = names.filter {
                !RequirementGrounding.keep([$0], in: point).kept.isEmpty
            }
            return RequirementPoint(
                text: point, named: named, isPreferred: preferred,
                isCheckable: isCheckable(point, named: named, vocabulary: vocabulary))
        }
    }

    /// Longest requirement treated as a name in its own right. "Kubernetes" and "machine
    /// learning" are checked literally, as they always were; a sentence is not a name.
    static let longestName = 3

    /// Whether code has anything to match for this requirement.
    ///
    /// One of: an extracted name inside it, a skill-vocabulary concept inside it (the vocabulary
    /// knows "mentored" demonstrates "led a team"), or a requirement short enough to be a name.
    public static func isCheckable(
        _ requirement: String, named: [String] = [], vocabulary: SkillVocabulary = SkillVocabulary()
    ) -> Bool {
        if !named.isEmpty { return true }
        // evidenceTerms always holds the phrase itself; anything more is a vocabulary entry.
        if vocabulary.evidenceTerms(for: requirement).count > 1 { return true }
        return requirement.split(whereSeparator: \.isWhitespace).count <= longestName
    }
}
