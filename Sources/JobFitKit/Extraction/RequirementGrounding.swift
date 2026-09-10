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

    /// A requirement is kept when its words occur together in the posting.
    ///
    /// Contiguity is the point. Matching loose words would let any requirement assembled from
    /// vocabulary scattered across a long page pass, which is the failure being fixed.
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

    private static func tokens(of text: String) -> [String] {
        SourceGrounding.normalize(text).split(separator: " ").map(String.init)
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        for start in 0...(haystack.count - needle.count) {
            if Array(haystack[start..<(start + needle.count)]) == needle { return true }
        }
        return false
    }
}
