import Foundation

/// Decides whether a `regionLocked` posting covers the country the user may work in.
///
/// Important boundary (brief 0.3 and 12): this matches against the *region label the model
/// extracted* (e.g. "EMEA", "Asia-Pacific"), never against the raw posting text. Eligibility
/// itself is inferred from meaning by the model; this type only turns the model's answer into
/// a deterministic yes/no/ambiguous gate, which is what brief 6 and 10 ask for.
public enum RegionCoverage: String, Sendable {
    case covered
    case notCovered
    /// The region is named but whether the user's country falls inside it cannot be decided.
    /// Falls through to `needsReview` rather than guessing (brief 12).
    case ambiguous

    public static func evaluate(
        regionLabel: String?,
        for profile: EligibilityProfile = .indonesia
    ) -> RegionCoverage {
        guard let regionLabel, !regionLabel.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .ambiguous
        }
        let tokens = tokenize(regionLabel)
        guard !tokens.isEmpty else { return .ambiguous }

        let covering = Set(profile.coveringRegionTerms)
        // A region wording the system does not recognise cannot be judged either way, so it is
        // left out of both counts rather than being read as an exclusion.
        let recognised = tokens.filter { matches($0, EligibilityProfile.knownRegionTerms) }
        guard !recognised.isEmpty else { return .ambiguous }

        // "Remote APAC or EMEA" covers an Indonesian applicant through its APAC half, so one
        // covering region is enough regardless of what else is listed.
        if recognised.contains(where: { matches($0, covering) }) { return .covered }
        return .notCovered
    }

    /// Splits "Remote - EMEA / LATAM (excluding UK)" into comparable region tokens.
    private static func tokenize(_ label: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",/|&()[]").union(.newlines)
        return label
            .lowercased()
            .components(separatedBy: separators)
            .flatMap { $0.components(separatedBy: " or ") }
            .flatMap { $0.components(separatedBy: " and ") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -–—.:;")) }
            .filter { !$0.isEmpty }
    }

    /// Whole-token comparison. Substring matching would make "us" hit "australia"
    /// and "sea" hit "research".
    private static func matches(_ token: String, _ terms: some Collection<String>) -> Bool {
        if terms.contains(token) { return true }
        return token.split(separator: " ").map(String.init).contains { terms.contains($0) }
    }
}
