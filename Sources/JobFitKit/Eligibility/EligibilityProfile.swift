import Foundation

/// Where the person using the app is allowed to work.
///
/// This used to be a constant. It is a value because the rule it drives is the one piece of the
/// system that is genuinely personal: a posting restricted to EMEA is worthless to someone who
/// may only work in Indonesia and is the best posting on the page for someone in Germany. Wired
/// as a constant, the app would tell that second person a job they can take is `filteredOut`,
/// with a confident reason attached. Wrong quietly is the worst way to be wrong.
public struct EligibilityProfile: Codable, Sendable, Equatable {
    /// Shown in the reason text, so it reads as the user's own situation.
    public let homeCountry: String

    /// Region wordings that include the home country. Compared against the region label the
    /// model read out of the posting, never against the posting text itself (brief 0.3).
    public let coveringRegionTerms: [String]

    public init(homeCountry: String, coveringRegionTerms: [String]) {
        self.homeCountry = homeCountry
        self.coveringRegionTerms = coveringRegionTerms.map { $0.lowercased() }
    }

    /// The default until a settings screen exists (phase 5). Same behaviour the hardcoded
    /// version had, so nothing changes for the person this was first built for.
    public static let indonesia = EligibilityProfile(
        homeCountry: "Indonesia",
        coveringRegionTerms: [
            "apac", "asia pacific", "asia-pacific", "asiapacific",
            "asia", "southeast asia", "south east asia", "south-east asia",
            "sea", "asean", "asia timezone", "asia timezones", "indonesia",
        ]
    )

    /// Region wordings the system recognises at all. A term in here that is not in
    /// `coveringRegionTerms` is a region that excludes the user. A term in neither is unknown,
    /// and unknown must fall through to review rather than to a guess (brief 12).
    public static let knownRegionTerms: Set<String> = [
        "apac", "asia pacific", "asia-pacific", "asiapacific", "asia",
        "southeast asia", "south east asia", "south-east asia", "sea", "asean",
        "asia timezone", "asia timezones", "indonesia", "singapore", "malaysia",
        "philippines", "thailand", "vietnam", "india", "japan", "korea", "china",
        "emea", "eu", "europe", "european union", "eea", "uk", "united kingdom",
        "britain", "ireland", "germany", "france", "spain", "portugal",
        "netherlands", "poland", "americas", "north america", "us", "usa",
        "united states", "canada", "mexico", "latam", "latin america",
        "south america", "brazil", "anz", "australia", "new zealand",
        "africa", "middle east", "mena",
    ]
}
