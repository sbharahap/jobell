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
        // Eligibility informs; it never gates. Brief 6 made it a gate that skipped the skills
        // entirely, and the user replaced that on 2026-09-13 after set A measured the reading:
        // right for 13 of 40 postings, with four Indeed pages read as needing work authorisation
        // because of "You must create an Indeed account". A gate trusting that would hide good
        // jobs on a misread. The reading and its quotes travel in `eligibility` and the reason,
        // and whether to pursue the job stays the user's decision (brief 0.5).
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
                tier: tier, total: requiredResults.filter { $0.classification != .yourCall }.count,
                gaps: gaps, unverified: unverified,
                yoursToJudge: requiredResults.filter { $0.classification == .yourCall },
                eligibility: eligibility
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
        yoursToJudge: [SkillResult],
        eligibility: EligibilityDecision
    ) -> String {
        var parts: [String] = []
        switch tier {
        case .strongFit:
            parts.append("Every one of the \(total) checkable requirements is backed by your documents.")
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
        if !yoursToJudge.isEmpty {
            // Not a gap and not a strength. Said as what it is: a limit of what code can check.
            parts.append("Yours to judge, because nothing in them can be checked in code: \(yoursToJudge.map(\.skill).joined(separator: "; ")).")
        }
        parts.append(eligibility.reason)
        return parts.joined(separator: " ")
    }
}
