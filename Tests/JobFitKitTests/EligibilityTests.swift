import Testing
@testable import JobFitKit

@Suite("Region coverage")
struct RegionCoverageTests {
    @Test("regions that include Indonesia", arguments: [
        "APAC", "Asia-Pacific", "Asia Pacific", "Southeast Asia", "SEA", "ASEAN",
        "Asia timezones", "Indonesia", "Remote - APAC",
    ])
    func covered(_ label: String) {
        #expect(RegionCoverage.evaluate(regionLabel: label) == .covered)
    }

    @Test("regions that exclude Indonesia", arguments: [
        "EMEA", "EU", "Europe", "Americas", "North America", "US", "United States",
        "LATAM", "UK", "Canada",
    ])
    func notCovered(_ label: String) {
        #expect(RegionCoverage.evaluate(regionLabel: label) == .notCovered)
    }

    @Test("an unrecognised or missing region is ambiguous, never a guess")
    func ambiguous() {
        #expect(RegionCoverage.evaluate(regionLabel: nil) == .ambiguous)
        #expect(RegionCoverage.evaluate(regionLabel: "") == .ambiguous)
        #expect(RegionCoverage.evaluate(regionLabel: "our core markets") == .ambiguous)
    }

    @Test("a multi-region posting passes on the half that covers Indonesia")
    func multiRegion() {
        #expect(RegionCoverage.evaluate(regionLabel: "EMEA or APAC") == .covered)
        #expect(RegionCoverage.evaluate(regionLabel: "US, LATAM") == .notCovered)
    }

    /// Substring matching would make "us" match "australia" and "sea" match "research".
    @Test("matching is by whole token, not substring")
    func wholeTokenMatching() {
        #expect(RegionCoverage.evaluate(regionLabel: "Australia") == .notCovered)
        #expect(RegionCoverage.evaluate(regionLabel: "research markets") == .ambiguous)
    }
}

@Suite("Eligibility gate")
struct EligibilityGateTests {
    func decide(_ eligibility: WorkEligibility, region: String? = nil) -> EligibilityOutcome {
        EligibilityGate.decide(eligibility: eligibility, regionLabel: region, signals: []).outcome
    }

    @Test("worldwide classes pass")
    func worldwidePasses() {
        #expect(decide(.openWorldwide) == .pass)
        #expect(decide(.worldwideWithConstraints) == .pass)
    }

    @Test("a foreign work-authorization requirement is filtered out")
    func authorizationFiltered() {
        #expect(decide(.needsWorkAuthorization) == .filteredOut)
    }

    @Test("region locking is decided by whether Indonesia is covered")
    func regionLocking() {
        #expect(decide(.regionLocked, region: "APAC") == .pass)
        #expect(decide(.regionLocked, region: "EMEA") == .filteredOut)
        #expect(decide(.regionLocked, region: "our core markets") == .needsReview)
        #expect(decide(.regionLocked, region: nil) == .needsReview)
    }

    /// Brief 6 and 12: an unreadable posting is surfaced, never quietly dropped.
    @Test("unclear goes to review rather than being discarded")
    func unclearReviewed() {
        #expect(decide(.unclear) == .needsReview)
    }

    @Test("the quoted signals survive into the decision so the user can override it")
    func signalsPreserved() {
        let quote = "Candidates must be authorized to work in the United States."
        let decision = EligibilityGate.decide(
            eligibility: .needsWorkAuthorization, regionLabel: nil, signals: [quote]
        )
        #expect(decision.signals == [quote])
        #expect(!decision.reason.isEmpty)
    }
}

@Suite("Eligibility evidence validator")
struct EligibilityValidatorTests {
    let posting = """
    Senior Backend Engineer at Northwind Labs. Remote.
    We are a distributed team of 40 people across 14 countries.
    Candidates must be authorized to work in the United States.
    """

    @Test("a claim backed by a real sentence from the posting survives")
    func groundedClaimSurvives() {
        let outcome = EligibilityValidator.validate(
            eligibility: .needsWorkAuthorization,
            signals: ["Candidates must be authorized to work in the United States."],
            in: posting
        )
        #expect(outcome.eligibility == .needsWorkAuthorization)
        #expect(outcome.downgradeReason == nil)
    }

    /// The observed failure this rule exists for: the model answered openWorldwide on a posting
    /// whose only location wording was "Remote", quoting the single word as its evidence.
    @Test("a worldwide claim quoting one word is downgraded to unclear")
    func oneWordEvidenceDowngraded() {
        let outcome = EligibilityValidator.validate(
            eligibility: .openWorldwide, signals: ["Remote"], in: posting
        )
        #expect(outcome.eligibility == .unclear)
        #expect(outcome.downgradeReason != nil)
    }

    @Test("a claim quoting a sentence that is not in the posting is downgraded")
    func inventedEvidenceDowngraded() {
        let outcome = EligibilityValidator.validate(
            eligibility: .openWorldwide,
            signals: ["We welcome applicants from every country on earth."],
            in: posting
        )
        #expect(outcome.eligibility == .unclear)
        #expect(outcome.signals.isEmpty)
    }

    @Test("a restriction with no evidence is downgraded rather than trusted")
    func unevidencedRestrictionDowngraded() {
        let outcome = EligibilityValidator.validate(
            eligibility: .needsWorkAuthorization, signals: [], in: posting
        )
        #expect(outcome.eligibility == .unclear)
    }

    /// Downgrades must only ever move toward review. A validator that could filter a job out
    /// would be deciding eligibility by rule, which brief 0.3 forbids.
    @Test("downgrades never produce a filteredOut outcome on their own")
    func downgradesAreSafe() {
        for eligibility in WorkEligibility.allCases {
            let outcome = EligibilityValidator.validate(
                eligibility: eligibility, signals: ["Remote"], in: posting
            )
            if outcome.downgradeReason != nil {
                #expect(outcome.eligibility == .unclear)
                let decision = EligibilityGate.decide(
                    eligibility: outcome.eligibility, regionLabel: nil, signals: outcome.signals
                )
                #expect(decision.outcome == .needsReview)
            }
        }
    }
}

@Suite("Eligibility profiles")
struct EligibilityProfileTests {
    /// The rule that used to be hardcoded. Kept as a test so the default cannot drift.
    let indonesia = EligibilityProfile.indonesia

    let germany = EligibilityProfile(
        homeCountry: "Germany",
        coveringRegionTerms: ["emea", "eu", "europe", "european union", "eea", "germany"]
    )

    @Test("the same region flips with the user's country")
    func sameRegionFlips() {
        #expect(RegionCoverage.evaluate(regionLabel: "EMEA", for: indonesia) == .notCovered)
        #expect(RegionCoverage.evaluate(regionLabel: "EMEA", for: germany) == .covered)
        #expect(RegionCoverage.evaluate(regionLabel: "APAC", for: indonesia) == .covered)
        #expect(RegionCoverage.evaluate(regionLabel: "APAC", for: germany) == .notCovered)
    }

    /// A German applicant seeing "Remote EMEA" marked filteredOut, with a confident reason,
    /// is the failure this parameterisation exists to prevent.
    @Test("the decision and its reason follow the profile")
    func decisionFollowsProfile() {
        let forIndonesia = EligibilityGate.decide(
            eligibility: .regionLocked, regionLabel: "EMEA", signals: [], profile: indonesia
        )
        let forGermany = EligibilityGate.decide(
            eligibility: .regionLocked, regionLabel: "EMEA", signals: [], profile: germany
        )
        #expect(forIndonesia.outcome == .filteredOut)
        #expect(forGermany.outcome == .pass)
        #expect(forIndonesia.reason.contains("Indonesia"))
        #expect(forGermany.reason.contains("Germany"))
    }

    /// An unrecognised region must not be read as an exclusion just because it is not on the
    /// covering list. Unknown goes to review (brief 12).
    @Test("an unrecognised region is ambiguous for every profile")
    func unknownStaysAmbiguous() {
        for profile in [indonesia, germany] {
            #expect(RegionCoverage.evaluate(regionLabel: "our core markets", for: profile) == .ambiguous)
            #expect(RegionCoverage.evaluate(regionLabel: "Nordics", for: profile) == .ambiguous)
        }
    }

    @Test("one covering region in a list is enough")
    func oneCoveringRegionIsEnough() {
        #expect(RegionCoverage.evaluate(regionLabel: "EMEA or APAC", for: indonesia) == .covered)
        #expect(RegionCoverage.evaluate(regionLabel: "EMEA or APAC", for: germany) == .covered)
        #expect(RegionCoverage.evaluate(regionLabel: "US, LATAM", for: indonesia) == .notCovered)
    }
}

@Suite("Skill vocabulary")
struct SkillVocabularyTests {
    let vocabulary = SkillVocabulary()

    /// Brief 5: "PyTorch", "pytorch" and "Torch" are one skill. Without this, matching fails
    /// for reasons unrelated to the model's ability.
    @Test("spelling variants normalise to one canonical name", arguments: [
        ("pytorch", "PyTorch"), ("Torch", "PyTorch"), ("PyTorch", "PyTorch"),
        ("postgres", "PostgreSQL"), ("cv2", "OpenCV"), ("keras", "TensorFlow"),
    ])
    func normalises(_ written: String, _ expected: String) {
        #expect(vocabulary.canonical(for: written) == expected)
    }

    /// An unknown skill passes through rather than vanishing. The vocabulary is incomplete by
    /// nature, and dropping a real skill is worse than failing to normalise it.
    @Test("an unknown skill is passed through, not dropped")
    func unknownPassesThrough() {
        #expect(vocabulary.canonical(for: "Elixir") == "Elixir")
    }

    /// The measured failure this exists for: a posting asks for the concept, the evidence names
    /// the tool, and neither BM25 nor the flat vectors bridge the two.
    @Test("a concept expands to the tools that evidence it")
    func expandsConceptToTools() {
        let terms = vocabulary.expansionTerms(for: "modern computer vision techniques")
        #expect(terms.contains("YOLO"))
        #expect(terms.contains("object detection"))
        #expect(terms.contains("OpenCV"))
    }

    /// One-way on purpose: PyTorch is evidence of deep learning, and "deep learning" on its own
    /// is not evidence of PyTorch.
    @Test("expansion does not run from the specific back to the general")
    func expansionIsOneWay() {
        let fromConcept = vocabulary.expansionTerms(for: "deep learning")
        #expect(fromConcept.contains("PyTorch"))
        let fromTool = vocabulary.expansionTerms(for: "PyTorch")
        #expect(!fromTool.contains("Deep Learning"))
    }

    @Test("a query naming nothing in the vocabulary expands to nothing")
    func noSpuriousExpansion() {
        #expect(vocabulary.expansionTerms(for: "willingness to relocate").isEmpty)
    }
}
