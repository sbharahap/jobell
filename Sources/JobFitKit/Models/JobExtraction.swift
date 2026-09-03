import Foundation

/// The assembled posting, built from three model calls plus the deterministic pass.
/// Flat by design; `@Generable` never touches this type (brief 4).
public struct JobExtraction: Codable, Sendable {
    public var title: String?
    public var company: String?
    public var workplaceType: WorkplaceType?
    public var remoteScope: RemoteScope?
    public var country: String?
    public var regionLabel: String?
    public var eligibility: WorkEligibility
    /// Sentences quoted from the posting that the eligibility class rests on (brief 12).
    public var eligibilitySignals: [String]
    public var employmentType: EmploymentType?
    public var seniority: Seniority?
    public var salaryMin: Int?
    public var salaryMax: Int?
    public var currency: String?
    /// Never converted between periods. See `SalaryPeriod`.
    public var salaryPeriod: SalaryPeriod
    /// ISO-8601 date. Usually nil: most remote postings are rolling. Never guessed (brief 13).
    public var applyDeadline: String?
    public var requiredSkills: [String]
    public var preferredSkills: [String]
    public var responsibilities: [String]
    public var applyURL: String?

    /// Per-field certainty, keyed by the property name. Required by brief 4 and surfaced in
    /// the UI so that `unclear` and `notFound` look different from `confirmed`.
    public var confidenceByField: [String: Confidence]

    /// The deterministic work-rights decision layered on top of the model's classification.
    public var eligibilityDecision: EligibilityDecision

    /// Set when the evidence validator downgraded the model's eligibility claim. The rate of
    /// these is itself a metric: it measures how often the model asserts evidence it does not
    /// have (brief 6).
    public var eligibilityDowngrade: String?

    public func confidence(_ field: String) -> Confidence {
        confidenceByField[field] ?? .notFound
    }

    /// Fields the user should check, for the UI to highlight.
    public var uncertainFields: [String] {
        confidenceByField
            .filter { $0.value == .unclear || $0.value == .notFound }
            .keys
            .sorted()
    }
}
