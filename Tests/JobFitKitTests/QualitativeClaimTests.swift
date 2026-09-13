import Testing
@testable import JobFitKit

/// Claims of standing, leadership and scale that the documents do not make (brief 0.1, 7.2).
///
/// The validator checked technology names and figures only. Probed on 2026-09-13, it passed
/// "Led a team ... serving many customer teams" and "scalable, reliable full-stack solutions"
/// added to a line whose evidence said neither, and on real output 10 of 36 offered suggestions
/// added words absent from the line and its evidence, among them "Expert in Prompt Engineering".
/// Set C could not see any of it, because it searches for skill names.
@Suite("Qualitative claims")
struct QualitativeClaimTests {
    let original = "Built an LLM pipeline in Python for document question answering."
    let evidence = ["c1": "Built an LLM pipeline in Python for document question answering over internal PDFs."]

    func check(_ proposed: String, evidence: [String: String]? = nil, original: String? = nil) -> Suggestion {
        TailoringValidator(evidenceChunks: evidence ?? self.evidence).validate(Suggestion(
            id: "s", anchorRange: AnchorRange(location: 0, length: 0),
            originalText: original ?? self.original, proposedText: proposed,
            reason: "", evidenceIds: ["c1"]))
    }

    @Test("self-rating the documents do not make is blocked", arguments: [
        "Expert in LLM pipelines built in Python for document question answering.",
        "Built an LLM pipeline in Python with deep expertise in document question answering.",
        "Seasoned engineer who built an LLM pipeline in Python for document question answering.",
    ])
    func selfRatingIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    @Test("leadership the documents do not show is blocked", arguments: [
        "Led a team building an LLM pipeline in Python for document question answering.",
        "Mentored engineers while building an LLM pipeline in Python for document question answering.",
    ])
    func leadershipIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    @Test("scale the documents do not state is blocked", arguments: [
        "Built scalable, reliable LLM solutions in Python for document question answering.",
        "Built an LLM pipeline in Python for large-scale document question answering.",
        "Built an LLM pipeline in Python serving many customer teams with question answering.",
        "Built an LLM pipeline in Python for real-time document question answering.",
    ])
    func scaleIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    /// The rule is about adding, not about the words. A claim the evidence makes is the user's.
    @Test("a claim word the evidence already makes is allowed")
    func supportedClaimIsAllowed() {
        let evidence = ["c1": "Led a team of four to build a scalable LLM pipeline in Python."]
        let out = check("Led a team of four building a scalable Python LLM pipeline.", evidence: evidence)
        #expect(out.rejectionReason == nil)
    }

    /// Ordinary rewording must survive, or the validator blocks the feature it protects.
    @Test("rewording without a claim is allowed", arguments: [
        "Developed a Python LLM pipeline for document question answering.",
        "Designed and shipped an LLM pipeline in Python for document question answering.",
    ])
    func rewordingIsAllowed(_ proposed: String) {
        #expect(check(proposed).rejectionReason == nil)
    }

    /// Words that contain a claim word but are not claims.
    @Test("technical terms that merely contain a claim word are not claims")
    func technicalTermsAreNotClaims() {
        let original = "Trained deep learning models for a Master's thesis on document question answering."
        let evidence = ["c1": "Master's thesis: deep learning models for document question answering."]
        let out = check("Trained deep learning models for document question answering in a Master's thesis.",
                        evidence: evidence, original: original)
        #expect(out.rejectionReason == nil)
    }

    @Test("the rejection names the claim that was added")
    func rejectionNamesTheClaim() {
        let reason = check("Led a team building an LLM pipeline in Python for document question answering.")
            .rejectionReason ?? ""
        #expect(reason.contains("led"))
    }
}
