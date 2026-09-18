import Foundation

/// Downgrades an eligibility classification that its own quoted evidence does not support.
///
/// Same shape as the skill-evidence validator in brief 6, applied to the field brief 12 calls the
/// core feature: a claim without evidence becomes the uncertain class rather than being trusted.
/// Downgrades always move toward `unclear`, which routes to `needsReview` and is shown to the
/// user. The validator can never filter a job out on its own.
public enum EligibilityValidator {
    /// A quoted signal must be sentence-shaped to establish anything.
    ///
    /// This exists because of an observed failure: on a posting whose only location wording was
    /// "Remote", the model answered `openWorldwide` and offered the single word "Remote" as its
    /// evidence. Brief 4 forbids exactly that inference. The check is structural, not lexical -
    /// it asks whether the evidence is a statement, never which words it contains, so it does not
    /// reintroduce the keyword matching brief 0.3 rules out.
    static let minimumWordsForAStatement = 6

    public struct Outcome: Sendable {
        public let eligibility: WorkEligibility
        public let signals: [String]
        /// Non-nil when a downgrade happened. Recorded so the downgrade rate can be reported
        /// as a metric (brief 6).
        public let downgradeReason: String?
    }

    public static func validate(
        eligibility: WorkEligibility,
        signals: [String],
        in source: String
    ) -> Outcome {
        let grounded = SourceGrounding.keepGroundedSignals(signals, in: source)
        let invented = signals.count - grounded.count

        switch eligibility {
        case .openWorldwide, .worldwideWithConstraints:
            // Claiming global reach is a positive assertion about what the posting says.
            // It needs a real sentence behind it.
            guard grounded.contains(where: isStatement) else {
                let detail = invented > 0
                    ? "\(invented) of \(signals.count) quoted signals were not found in the posting"
                    : "no quoted signal was a full sentence stating hiring reach"
                return Outcome(
                    eligibility: .unclear,
                    signals: grounded,
                    downgradeReason: "\(eligibility.rawValue) -> unclear: \(detail)"
                )
            }

        case .needsWorkAuthorization, .regionLocked:
            // A restriction still needs evidence, because the quote is what lets the user
            // override a misread (brief 12).
            guard !grounded.isEmpty else {
                return Outcome(
                    eligibility: .unclear,
                    signals: [],
                    downgradeReason: "\(eligibility.rawValue) -> unclear: no quoted signal was found in the posting"
                )
            }

        case .unclear:
            break
        }

        return Outcome(eligibility: eligibility, signals: grounded, downgradeReason: nil)
    }

    private static func isStatement(_ signal: String) -> Bool {
        signal.split(whereSeparator: { $0 == " " || $0.isNewline }).count >= minimumWordsForAStatement
    }
}
