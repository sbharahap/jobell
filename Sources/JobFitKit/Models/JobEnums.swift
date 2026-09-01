import Foundation

/// Per-field certainty. Tracked for every extracted field and surfaced in the UI (brief 4).
public enum Confidence: String, Codable, Sendable, CaseIterable {
    case confirmed, likely, unclear, notFound
}

public enum WorkplaceType: String, Codable, Sendable, CaseIterable {
    case remote, hybrid, onsite
}

/// Never default to `.worldwide`. A posting that says only "Remote" is `.unspecified` (brief 4).
public enum RemoteScope: String, Codable, Sendable, CaseIterable {
    case worldwide, country, region, unspecified
}

public enum EmploymentType: String, Codable, Sendable, CaseIterable {
    case fullTime, partTime, contract, internship, temporary, unspecified
}

public enum Seniority: String, Codable, Sendable, CaseIterable {
    case intern, junior, mid, senior, lead, principal, unspecified
}

public enum SkillClassification: String, Codable, Sendable, CaseIterable {
    case strong, partial, gap, unknown
}

public enum FitTier: String, Codable, Sendable, CaseIterable {
    case strongFit, stretchFit, notReady, needsReview, filteredOut
}
