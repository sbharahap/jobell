import Foundation

/// One requirement judged against the user's documents (brief 6).
///
/// `evidenceIds` is not decoration. Brief 0.2 requires every assessment to point at a source
/// document, and anything that cannot is downgraded. The rationale is shown to the user beside
/// the evidence so they can disagree with it.
public struct SkillResult: Codable, Sendable, Equatable {
    public let skill: String
    public let classification: SkillClassification
    public let evidenceIds: [String]
    public let rationale: String
    /// Set when the validator overruled the model. Recorded rather than hidden: the rate of
    /// these measures how often the model claims evidence it does not have (brief 6).
    ///
    /// It also carries a distinction the two classes cannot. Both a downgraded claim and a
    /// genuine absence end up `notEvidenced`, but they mean different things: one is "your
    /// documents do not show this", the other is "something was claimed and could not be
    /// checked". Telling someone the first when you mean the second is a real harm, so the
    /// reason travels with the result and the UI has to show it.
    public let downgradeReason: String?

    /// True when this landed on `notEvidenced` because a claim failed its check, rather than
    /// because the documents simply do not show the skill.
    public var wasDowngraded: Bool { downgradeReason != nil }

    /// Evidence passages dropped to fit the context window. Recorded because a claim can turn
    /// into `notEvidenced` simply because its proof did not fit, and that must not read as
    /// "your documents do not show this".
    public var droppedEvidence: Int = 0

    public init(
        skill: String,
        classification: SkillClassification,
        evidenceIds: [String],
        rationale: String,
        downgradeReason: String? = nil,
        droppedEvidence: Int = 0
    ) {
        self.droppedEvidence = droppedEvidence
        self.skill = skill
        self.classification = classification
        self.evidenceIds = evidenceIds
        self.rationale = rationale
        self.downgradeReason = downgradeReason
    }
}

/// The overall verdict on a posting (brief 6). A tier, never a percentage: a number like "89%"
/// implies a calibration that cannot be demonstrated.
public struct FitAssessment: Codable, Sendable {
    public let tier: FitTier
    /// Always shown with the tier. For `filteredOut` and `needsReview` it carries the quoted
    /// posting sentences, so the user can judge the call themselves and override it.
    public let reason: String
    public let eligibility: EligibilityDecision
    public let requiredResults: [SkillResult]
    public let preferredResults: [SkillResult]

    /// Requirements the documents genuinely do not show.
    public var gaps: [SkillResult] {
        requiredResults.filter { $0.classification == .notEvidenced && !$0.wasDowngraded }
    }

    /// Requirements code cannot check, handed to the user with passages rather than a verdict.
    /// Neither gaps nor strengths, and never counted toward the tier (option A, 2026-09-13).
    public var yoursToJudge: [SkillResult] {
        requiredResults.filter { $0.classification == .yourCall }
    }

    /// Requirements where a claim was made and could not be verified. Kept apart from `gaps`
    /// because the two say different things about the user.
    public var unverified: [SkillResult] {
        requiredResults.filter { $0.wasDowngraded }
    }
}
