import Foundation

/// Per-field certainty. Tracked for every extracted field and surfaced in the UI (brief 4).
public enum Confidence: String, Codable, Sendable, CaseIterable {
    case confirmed, likely, unclear, notFound
}

public enum WorkplaceType: String, Codable, Sendable, CaseIterable {
    case remote, hybrid, onsite
}

/// Never default to `.worldwide`. A posting that says only "Remote" is `.unspecified` (brief 4).
///
/// Displayed in the UI but deliberately not scored by the eval harness: it overlaps
/// `WorkEligibility`, which decides the outcome on its own now that eligibility filtering is a
/// supporting feature.
public enum RemoteScope: String, Codable, Sendable, CaseIterable {
    case worldwide, country, region, unspecified
}

public enum EmploymentType: String, Codable, Sendable, CaseIterable {
    case fullTime, partTime, contract, internship, temporary, unspecified
}

/// `entry` is kept apart from `junior` because Indonesian postings routinely advertise
/// "fresh graduate" or "entry level" roles, and that is a different proposition from junior.
///
/// There is no `intern` case: an internship is a kind of employment, not a level of seniority,
/// and it is already carried by `EmploymentType.internship`. Having it in both places would let
/// one posting be labeled two different ways (brief 4).
public enum Seniority: String, Codable, Sendable, CaseIterable {
    case entry, junior, mid, senior, lead, principal, unspecified
}

/// Whether a salary figure is per hour, per month, per year, and so on.
///
/// Without this a salary is not comparable: Indonesian postings quote monthly rupiah and
/// international ones quote yearly dollars, and the two numbers mean nothing side by side.
/// The period is recorded as the posting writes it and never converted, because converting
/// means assuming how many months or hours a year the role runs (brief 0.1).
public enum SalaryPeriod: String, Codable, Sendable, CaseIterable {
    case hourly, daily, weekly, monthly, yearly, unspecified
}

/// Whether the user's documents show a requirement.
///
/// Two cases, not four. An earlier version had strong, partial, gap and unknown, and the
/// distinction between strong and partial could not be defended: nothing in a resume bullet
/// says whether someone's Python is strong or partial, and brief 6 computes the same tier
/// either way. Naming a difference the system cannot see invites the reader to believe it.
///
/// These describe the *evidence*, never the person. `evidenced` means the documents show this
/// requirement, not that the user is good at it.
public enum SkillClassification: String, Codable, Sendable, CaseIterable {
    case evidenced, notEvidenced
    /// Nothing in the requirement can be matched in code, so no verdict is given: the passages
    /// found for it are shown and the user decides (option A, 2026-09-13). Never counted as a
    /// gap, because "your documents do not show this" is a claim the check cannot support.
    case yourCall
}

public enum FitTier: String, Codable, Sendable, CaseIterable {
    case strongFit, stretchFit, notReady, needsReview, filteredOut
}
