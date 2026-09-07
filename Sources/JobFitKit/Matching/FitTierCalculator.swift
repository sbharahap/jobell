import Foundation

/// Turns eligibility and skill results into one tier (brief 6). Pure arithmetic: this is the
/// `computeFitTier` tool, and it never calls a model.
///
/// A tier rather than a percentage, because "89%" implies a calibration nobody can demonstrate
/// and that collapses the moment it is questioned.
public enum FitTierCalculator {
    /// Above this many required skills missing, the posting is not worth the user's evening.
    static let stretchGapLimit = 2

    /// Brief 6 defines the tiers over strong, partial and gap. Since strong and partial produce
    /// the same tier there, collapsing them to `evidenced` changes no outcome.
    ///
    /// A requirement that was claimed and failed its check counts against the tier exactly like
    /// one the documents never showed, but is named separately in the reason. "Your documents do
    /// not show this" and "something was claimed here and could not be checked" are different
    /// things to tell someone, and only the first is about them.
    public static func assess(
        eligibility: EligibilityDecision,
        requiredResults: [SkillResult],
        preferredResults: [SkillResult] = []
    ) -> FitAssessment {
        // Eligibility is a gate, checked before any skill arithmetic (brief 6). A posting that
        // needs work authorisation the user does not hold is worth nothing however well it fits,
        // so the skills are not even counted.
        switch eligibility.outcome {
        case .filteredOut:
            return FitAssessment(
                tier: .filteredOut,
                reason: eligibility.reason,
                eligibility: eligibility,
                requiredResults: requiredResults,
                preferredResults: preferredResults
            )
        case .needsReview:
            return FitAssessment(
                tier: .needsReview,
                reason: "Work eligibility could not be settled, so this needs your eye before anything else. \(eligibility.reason)",
                eligibility: eligibility,
                requiredResults: requiredResults,
                preferredResults: preferredResults
            )
        case .pass:
            break
        }

        let gaps = requiredResults.filter { $0.classification == .notEvidenced && !$0.wasDowngraded }
        let unverified = requiredResults.filter(\.wasDowngraded)
        let shortfall = gaps.count + unverified.count

        let tier: FitTier
        if shortfall == 0 {
            tier = .strongFit
        } else if shortfall <= stretchGapLimit {
            tier = .stretchFit
        } else {
            tier = .notReady
        }

        return FitAssessment(
            tier: tier,
            reason: Self.reason(
                tier: tier, total: requiredResults.count,
                gaps: gaps, unverified: unverified, eligibility: eligibility
            ),
            eligibility: eligibility,
            requiredResults: requiredResults,
            preferredResults: preferredResults
        )
    }

    private static func reason(
        tier: FitTier,
        total: Int,
        gaps: [SkillResult],
        unverified: [SkillResult],
        eligibility: EligibilityDecision
    ) -> String {
        var parts: [String] = []
        switch tier {
        case .strongFit:
            parts.append("Every one of the \(total) stated requirements is backed by your documents.")
        case .stretchFit:
            parts.append("\(total - gaps.count - unverified.count) of \(total) requirements are backed by your documents.")
        case .notReady:
            parts.append("Only \(total - gaps.count - unverified.count) of \(total) requirements are backed by your documents.")
        case .needsReview, .filteredOut:
            break
        }
        if !gaps.isEmpty {
            parts.append("Not shown anywhere: \(gaps.map(\.skill).joined(separator: ", ")).")
        }
        if !unverified.isEmpty {
            // Said plainly and kept apart from the gaps: this is the system admitting a limit,
            // not a judgement about the user.
            parts.append("Claimed but not verifiable: \(unverified.map(\.skill).joined(separator: ", ")). That is a limit of the search, not a finding about you.")
        }
        parts.append(eligibility.reason)
        return parts.joined(separator: " ")
    }
}
