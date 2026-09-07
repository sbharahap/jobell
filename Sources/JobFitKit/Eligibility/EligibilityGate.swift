import Foundation

/// Outcome of the eligibility check that runs *before* any skill matching (brief 6).
public enum EligibilityOutcome: String, Codable, Sendable {
    /// Eligible. Skill matching may proceed.
    case pass
    /// Incompatible with this user's work rights. Tier is `filteredOut`; skills are never computed.
    case filteredOut
    /// Cannot be decided from the posting. Surfaced to the user, never silently discarded.
    case needsReview
}

public struct EligibilityDecision: Codable, Sendable {
    public let outcome: EligibilityOutcome
    public let eligibility: WorkEligibility
    public let regionCoverage: String?
    /// Human-readable justification shown next to the tier (brief 6).
    public let reason: String
    /// Verbatim sentences from the posting that the classification rests on (brief 12).
    /// Lets the user judge for themselves and override a misread.
    public let signals: [String]

    public init(
        outcome: EligibilityOutcome,
        eligibility: WorkEligibility,
        regionCoverage: String?,
        reason: String,
        signals: [String]
    ) {
        self.outcome = outcome
        self.eligibility = eligibility
        self.regionCoverage = regionCoverage
        self.reason = reason
        self.signals = signals
    }
}

/// Deterministic gate applied on top of the model's eligibility classification.
///
/// Takes an `EligibilityProfile` rather than assuming one country, because which regions are
/// worth anything is the one genuinely personal rule in the system (brief 12).
/// The reading of meaning happens in the model; the decision about this user's work rights
/// happens here, in code, so it is auditable and testable (brief 10).
public enum EligibilityGate {
    public static func decide(
        eligibility: WorkEligibility,
        regionLabel: String?,
        signals: [String],
        profile: EligibilityProfile = .indonesia
    ) -> EligibilityDecision {
        switch eligibility {
        case .openWorldwide:
            return EligibilityDecision(
                outcome: .pass,
                eligibility: eligibility,
                regionCoverage: nil,
                reason: "Posting accepts candidates from anywhere.",
                signals: signals
            )

        case .worldwideWithConstraints:
            return EligibilityDecision(
                outcome: .pass,
                eligibility: eligibility,
                regionCoverage: nil,
                reason: "Global hiring with constraints (timezone, excluded countries, or sponsorship offered). Check the quoted signals for conditions that apply to you.",
                signals: signals
            )

        case .needsWorkAuthorization:
            return EligibilityDecision(
                outcome: .filteredOut,
                eligibility: eligibility,
                regionCoverage: nil,
                reason: "Requires the right to work in a country where you do not hold one. A concrete work-authorization requirement overrides friendly marketing language.",
                signals: signals
            )

        case .unclear:
            return EligibilityDecision(
                outcome: .needsReview,
                eligibility: eligibility,
                regionCoverage: nil,
                reason: "The posting does not state its work-authorization requirements. Not guessed either way; check manually.",
                signals: signals
            )

        case .regionLocked:
            let coverage = RegionCoverage.evaluate(regionLabel: regionLabel, for: profile)
            let region = regionLabel ?? "unnamed region"
            switch coverage {
            case .covered:
                return EligibilityDecision(
                    outcome: .pass,
                    eligibility: eligibility,
                    regionCoverage: coverage.rawValue,
                    reason: "Restricted to \(region), which covers \(profile.homeCountry).",
                    signals: signals
                )
            case .notCovered:
                return EligibilityDecision(
                    outcome: .filteredOut,
                    eligibility: eligibility,
                    regionCoverage: coverage.rawValue,
                    reason: "Restricted to \(region), which does not cover \(profile.homeCountry).",
                    signals: signals
                )
            case .ambiguous:
                return EligibilityDecision(
                    outcome: .needsReview,
                    eligibility: eligibility,
                    regionCoverage: coverage.rawValue,
                    reason: "Restricted to \(region), but whether \(profile.homeCountry) is included cannot be determined. Check manually.",
                    signals: signals
                )
            }
        }
    }
}
