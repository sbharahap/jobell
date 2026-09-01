import Foundation

/// Decides whether a `regionLocked` posting covers Indonesia.
///
/// Important boundary (brief 0.3 and 12): this matches against the *region label the model
/// extracted* (e.g. "EMEA", "Asia-Pacific"), never against the raw posting text. Eligibility
/// itself is inferred from meaning by the model; this type only turns the model's answer into
/// a deterministic yes/no/ambiguous gate, which is what brief 6 and 10 ask for.
public enum RegionCoverage: String, Sendable {
    case covered
    case notCovered
    /// The region is named but whether Indonesia falls inside it cannot be decided.
    /// Falls through to `needsReview` rather than guessing (brief 12).
    case ambiguous

    private static let coveredTerms = [
        "apac", "asia pacific", "asia-pacific", "asiapacific",
        "asia", "southeast asia", "south east asia", "south-east asia",
        "sea", "asean", "asia timezone", "asia timezones", "indonesia",
    ]

    private static let notCoveredTerms = [
        "emea", "eu", "europe", "european union", "eea", "uk",
        "united kingdom", "britain", "americas", "north america",
        "us", "usa", "united states", "canada", "latam",
        "latin america", "south america", "anz", "australia",
        "new zealand", "africa", "middle east", "mena",
    ]

    public static func evaluate(regionLabel: String?) -> RegionCoverage {
        guard let regionLabel, !regionLabel.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .ambiguous
        }
        let tokens = tokenize(regionLabel)
        guard !tokens.isEmpty else { return .ambiguous }

        let hasCovered = tokens.contains { matches($0, coveredTerms) }
        let hasNotCovered = tokens.contains { matches($0, notCoveredTerms) }

        // "Remote APAC or EMEA" covers Indonesia through its APAC half.
        if hasCovered { return .covered }
        if hasNotCovered { return .notCovered }
        return .ambiguous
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
    private static func matches(_ token: String, _ terms: [String]) -> Bool {
        let words = token.split(separator: " ").map(String.init)
        if terms.contains(token) { return true }
        return words.contains { terms.contains($0) }
    }
}
