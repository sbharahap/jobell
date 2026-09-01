import Foundation

/// The single most important field for this user (brief 12).
/// Inferred by the model from the meaning of the whole posting, never by keyword matching.
public enum WorkEligibility: String, Codable, Sendable, CaseIterable {
    /// Hires from anywhere, often via contractor or employer-of-record arrangements.
    case openWorldwide
    /// Global but with timezone requirements or sanctioned-country exclusions.
    /// Also where an explicit visa sponsorship offer lands (brief 12).
    case worldwideWithConstraints
    /// "Remote EMEA", "Remote LATAM" and similar. Whether Indonesia is covered is decided
    /// deterministically by `RegionCoverage`, not by the model.
    case regionLocked
    /// Requires the right to work in a specific country. Worthless to this user regardless of fit.
    case needsWorkAuthorization
    /// The posting does not say. Never guessed into another class.
    case unclear
}
