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
    public let downgradeReason: String?

    public init(
        skill: String,
        classification: SkillClassification,
        evidenceIds: [String],
        rationale: String,
        downgradeReason: String? = nil
    ) {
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

    public var gaps: [SkillResult] {
        requiredResults.filter { $0.classification == .gap }
    }
}
