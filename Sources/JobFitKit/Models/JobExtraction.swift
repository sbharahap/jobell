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
    /// The posting's requirement points as short phrases, one per bullet (option A, 2026-09-13).
    /// Technology names alone caught 56% of set A's labeled bullets; these carry the rest, such
    /// as "3+ years driving full-stack development with large-scale data".
    public var requiredPoints: [String] = []
    public var preferredPoints: [String] = []
    public var applyURL: String?

    /// Per-field certainty, keyed by the property name. Required by brief 4 and surfaced in
    /// the UI so that `unclear` and `notFound` look different from `confirmed`.
    /// Requirements the model returned that the posting does not contain, dropped before they
    /// reached the rest of the system.
    ///
    /// Kept and shown rather than discarded quietly: a drop is either the model inventing or the
    /// posting being read badly, and the user is the one who can tell which (brief 0.1).
    public var droppedRequirements: [String] = []

    /// The page's own sentence saying this posting is closed, when it says so. Not a judgement:
    /// the app does not guess at closure from dates or silence, only quotes a page that states it.
    public var closedNotice: String? = nil

    /// Lines set aside because the model refused the text with them in it and they read as a
    /// language it does not handle. Empty on almost every posting; shown when not, since a
    /// requirement could have been among them.
    public var omittedLines: [String] = []
    public var omittedLanguage: String? = nil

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
