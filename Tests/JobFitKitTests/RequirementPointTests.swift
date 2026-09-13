import Foundation
import Testing
@testable import JobFitKit

/// Covers option A, chosen by the user on 2026-09-13: each requirement point is kept as a phrase,
/// and only the points naming something code can check are checked by code.
///
/// Measured before this existed: extracting technology names alone caught 56% of set A's labeled
/// requirement bullets, dropping points such as "3+ years driving full-stack development with
/// large-scale data". And a validator that matches words downgraded "Track record of scalable,
/// reliable full-stack solutions" against a resume line describing an API serving 2 million
/// requests a day at 99.9% uptime - true evidence, written in other words.
@Suite("Requirement points")
struct RequirementPointTests {
    let names = ["React", "TypeScript", "Go", "Python", "SQL", "NoSQL"]

    @Test("a point is linked to the extracted names it contains")
    func namesAreLinked() {
        let points = RequirementPoint.link(
            ["Full-stack solutions with React, TypeScript, Go, Python"],
            names: names, preferred: false)
        #expect(points.first?.named == ["React", "TypeScript", "Go", "Python"])
        #expect(points.first?.isCheckable == true)
    }

    /// The case the user raised. A point with nothing code can match is not a gap: calling it
    /// "not shown in your documents" would be a verdict the check cannot make.
    @Test("a point naming nothing checkable is the user's to judge")
    func pointWithoutNamesIsYourCall() {
        let points = RequirementPoint.link(
            ["Track record of scalable, reliable full-stack solutions"],
            names: names, preferred: false)
        #expect(points.first?.named.isEmpty == true)
        #expect(points.first?.isCheckable == false)
    }

    /// A vocabulary concept counts as checkable: "Led a team" has terms the validator already
    /// knows, such as "mentored", so it can be checked in code like a technology can.
    @Test("a point naming a vocabulary concept is checkable")
    func vocabularyConceptIsCheckable() {
        let points = RequirementPoint.link(["Led a team of engineers"], names: [], preferred: false)
        #expect(points.first?.isCheckable == true)
    }

    /// "Go" must not be read into "Google" or "going", the same whole-word rule the grounding uses.
    @Test("a name is linked only as a whole word")
    func namesMatchWholeWords() {
        let points = RequirementPoint.link(
            ["Experience going beyond Google Cloud defaults"], names: ["Go"], preferred: false)
        #expect(points.first?.named.isEmpty == true)
    }

    @Test("required and preferred are kept apart")
    func sidesAreKept() {
        let points = RequirementPoint.link(["M.S. or PhD in Machine Learning"], names: [], preferred: true)
        #expect(points.first?.isPreferred == true)
    }

    /// The extraction stage for points is grounded like every other list: a point the posting
    /// does not contain is dropped and named.
    @Test("assemble grounds points against the posting")
    func assembleGroundsPoints() {
        let source = """
        Requirements
        • Proven track record of building scalable, reliable full-stack solutions
        • Experience building modern full-stack solutions using React and TypeScript
        """
        let result = JobExtractor().assemble(
            identity: nil, eligibility: nil, requirements: nil,
            points: JobRequirementPointsDraft(
                requiredPoints: [
                    "Track record of building scalable, reliable full-stack solutions",
                    "Ten years of Kubernetes",
                ],
                preferredPoints: []),
            source: source)
        #expect(result.requiredPoints == ["Track record of building scalable, reliable full-stack solutions"])
        #expect(result.droppedRequirements.contains("Ten years of Kubernetes"))
    }

    @Test("a refused points stage leaves the lists empty, not invented")
    func refusedPointsStageIsEmpty() {
        let result = JobExtractor().assemble(
            identity: nil, eligibility: nil, requirements: nil, points: nil, source: "anything at all")
        #expect(result.requiredPoints.isEmpty)
        #expect(result.preferredPoints.isEmpty)
    }
}

/// The matcher and tier side of option A.
@Suite("Yours to judge")
struct YoursToJudgeTests {
    let passes = EligibilityDecision(
        outcome: .pass, eligibility: .openWorldwide, regionCoverage: nil, reason: "", signals: [])

    func result(_ skill: String, _ classification: SkillClassification) -> SkillResult {
        SkillResult(skill: skill, classification: classification,
                    evidenceIds: classification == .notEvidenced ? [] : ["c1"], rationale: "")
    }

    @Test("a bare technology name stays checkable")
    func namesStayCheckable() {
        #expect(RequirementPoint.isCheckable("Kubernetes"))
        #expect(RequirementPoint.isCheckable("machine learning"))
    }

    @Test("a long requirement naming nothing known is not checkable")
    func sentenceWithoutNamesIsNot() {
        #expect(!RequirementPoint.isCheckable("Track record of scalable, reliable full-stack solutions"))
    }

    /// The whole point for the user: an uncheckable requirement must not drag the tier down as
    /// if the documents had failed to show it.
    @Test("a requirement left to the user does not count against the tier")
    func yourCallIsNotAGap() {
        let out = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .evidenced),
            result("Track record of scalable, reliable full-stack solutions", .yourCall),
            result("Full-stack development with large-scale data", .yourCall),
            result("Experience shipping to many customer teams", .yourCall),
        ])
        #expect(out.tier == .strongFit)
        #expect(out.gaps.isEmpty)
        #expect(out.yoursToJudge.count == 3)
        #expect(out.reason.contains("Yours to judge"))
        #expect(out.reason.contains("1 checkable"))
    }

    /// It must not be a way around the validator either: the validator leaves it alone only
    /// because it makes no claim.
    @Test("the evidence validator passes a yourCall result through unchanged")
    func validatorLeavesYourCallAlone() {
        let input = result("Track record of scalable solutions", .yourCall)
        let out = EvidenceValidator(chunkTexts: ["c1": "anything"]).validate(input)
        #expect(out.classification == .yourCall)
        #expect(out.downgradeReason == nil)
    }

    @Test("a yourCall result names passages, and says there is no verdict")
    func yourCallCarriesPassages() {
        let hits = (1...4).map {
            EvidenceHit(chunkID: "c\($0)", documentFilename: "resume.pdf", sectionLabel: "",
                        pageNumber: nil, text: "passage \($0)", score: Double(5 - $0),
                        semanticScore: 0, keywordScore: 0)
        }
        let out = SkillMatcher.yourCall("Track record of scalable solutions", hits: hits)
        #expect(out.evidenceIds == ["c1", "c2"])
        #expect(out.rationale.contains("no verdict"))
    }
}
