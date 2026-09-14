import Foundation
import Testing
@testable import JobFitKit

/// Measured on a RemoteOK posting fetched by the user, 2026-09-14.
///
/// The page has no main, article or nav element, so none of the cleanup applied, and the text
/// the model read opened with the site's menu, a 25-item benefits filter and some 200 countries.
/// Every one of them came back as a requirement - "Vision insurance", "Pay in crypto", "Falkland
/// Islands" - and grounding passed them all, because they are genuinely on the page. The posting
/// itself sits in `itemprop="description"`, the schema.org marking job boards use.
@Suite("Job page cleanup")
struct RemoteOKPageTests {
    let page = """
    <html><head><script type="application/ld+json">
    {"@context":"https://schema.org","@type":"JobPosting","title":"GenAI Engineer",
     "hiringOrganization":{"@type":"Organization","name":"Magic Compass Limited"},
     "description":"Short teaser only"}
    </script></head><body>
    <div class="menu">Join Remote OK Log in Post a job</div>
    <div class="benefits-filter-results"><div data-benefit="401k">401(k)</div><div>Vision insurance</div></div>
    <div data-location="FK">Falkland Islands</div>
    <div class="description" itemprop="description">
      <div class="company_profile">Magic Compass Limited</div>
      <p>We are looking for a GenAI Engineer.</p>
      <div><p>Requirements</p><ul><li>1-3 years building AI applications</li><li>Python and RAG</li></ul></div>
    </div>
    <div class="site-footer">Remote jobs Top jobs</div>
    </body></html>
    """

    @Test("the marked description is read, and the page around it is not")
    func descriptionIsPreferred() {
        let text = PostingFetcher.strippingMarkup(page)
        #expect(text.contains("1-3 years building AI applications"))
        #expect(text.contains("Python and RAG"))
        #expect(!text.contains("Vision insurance"))
        #expect(!text.contains("Falkland Islands"))
        #expect(!text.contains("Join Remote OK"))
    }

    /// Nested divs inside the description must not end it early.
    @Test("a description with nested elements is read to its end")
    func nestedDescriptionIsWhole() {
        #expect(PostingFetcher.strippingMarkup(page).contains("Python and RAG"))
    }

    /// The title and company the board states in its structured data lead the text, because the
    /// description alone often omits them.
    @Test("the structured title and company lead the text")
    func structuredIdentityLeads() {
        let text = PostingFetcher.strippingMarkup(page)
        #expect(text.hasPrefix("GenAI Engineer\nMagic Compass Limited"))
        #expect(!text.contains("Short teaser only"))
    }

    @Test("a page without a marked description is read as before")
    func unmarkedPageFallsBack() {
        let text = PostingFetcher.strippingMarkup("<body><main><p>Real posting.</p></main></body>")
        #expect(text == "Real posting.")
    }
}

/// The same page said "This job post is closed and the position is probably filled. Please do not
/// apply." The app analysed it, tailored a resume for it, and offered to track it.
@Suite("Closed postings")
struct ClosedPostingTests {
    @Test("a posting that says it is closed is recognised", arguments: [
        "This job post is closed and the position is probably filled. Please do not apply.",
        "This position has been filled.",
        "We are no longer accepting applications for this role.",
        "This job is no longer available.",
    ])
    func closedIsRecognised(_ text: String) {
        #expect(DeterministicExtractor.closedNotice(in: "Senior AI Engineer\n" + text + "\nRequirements") != nil)
    }

    /// Only a statement about this posting counts. Postings mention "closed" in other senses.
    @Test("ordinary uses of closed or filled are not a closed notice", arguments: [
        "You will work closely with a closed-loop control team.",
        "Fill in the application form and we will be in touch.",
        "Positions filled quickly, so apply early.",
    ])
    func ordinaryWordsAreNot(_ text: String) {
        #expect(DeterministicExtractor.closedNotice(in: text) == nil)
    }

    /// Quoted as written, so the user sees the page's own words rather than the app's summary.
    @Test("the notice is returned as the page wrote it")
    func noticeIsQuoted() {
        let notice = DeterministicExtractor.closedNotice(in: "Intro.\nThis position has been filled.\nMore.")
        #expect(notice == "This position has been filled.")
    }
}

/// "Vision insurance" was reported as shown in the user's documents, with a YOLO project as proof,
/// because the skill vocabulary gave Computer Vision the bare alias "vision".
@Suite("Vocabulary aliases")
struct VocabularyAliasTests {
    @Test("a benefit containing the word vision is not computer vision")
    func visionInsuranceIsNotCV() {
        let vocabulary = SkillVocabulary()
        #expect(!vocabulary.chunkSupports(skill: "Vision insurance",
                                           chunkText: "Trained a YOLOv8 detector for PPE compliance."))
    }

    @Test("a request for a CV is not computer vision")
    func curriculumVitaeIsNotCV() {
        #expect(!SkillVocabulary().chunkSupports(skill: "Send your CV and portfolio",
                                                chunkText: "Trained a YOLOv8 detector for PPE compliance."))
    }

    @Test("computer vision and vision models still match")
    func realVisionStillMatches() {
        let vocabulary = SkillVocabulary()
        #expect(vocabulary.chunkSupports(skill: "Computer Vision", chunkText: "Trained a YOLOv8 detector."))
        #expect(vocabulary.chunkSupports(skill: "Familiarity with vision foundation models such as SAM",
                                         chunkText: "Segmented colonies with FastSAM."))
    }
}

/// Two suggestions came back word for word the same, for different resume lines. Accepting both
/// puts one sentence in the resume twice.
@Suite("Repeated suggestions")
struct RepeatedSuggestionTests {
    func suggestion(_ id: String, _ text: String) -> Suggestion {
        Suggestion(id: id, anchorRange: AnchorRange(location: 0, length: 0),
                   originalText: "original \(id)", proposedText: text, reason: "", evidenceIds: ["c1"])
    }

    @Test("a later suggestion repeating an earlier one is rejected")
    func repeatIsRejected() {
        let out = ResumeTailor.rejectRepeats([
            suggestion("a", "Developed a machine learning model for stress levels."),
            suggestion("b", "Developed a machine learning model for stress levels."),
            suggestion("c", "Trained a YOLO detector."),
        ])
        #expect(out[0].rejectionReason == nil)
        #expect(out[1].rejectionReason != nil)
        #expect(out[1].finalText == "original b")
        #expect(out[2].rejectionReason == nil)
    }

    @Test("case and punctuation do not hide a repeat")
    func repeatIgnoresCase() {
        let out = ResumeTailor.rejectRepeats([
            suggestion("a", "Trained a YOLO detector."),
            suggestion("b", "trained a yolo detector"),
        ])
        #expect(out[1].rejectionReason != nil)
    }
}

/// A posting listing everything under "Requirements" had 7 of its 8 points filed as preferred,
/// despite the prompt's instruction to put everything in required when the posting separates
/// nothing. Set A: in 5 of 14 postings labeled with no preferred section, the model filed points
/// as preferred anyway. The fit tier counts required points only, so this made requirements look
/// like bonuses.
@Suite("Preferred needs a stated preference")
struct PreferredSectionTests {
    let points = JobRequirementPointsDraft(
        requiredPoints: ["1-3 years building AI applications"],
        preferredPoints: ["Hands-on experience with leading AI models", "Basic programming skills in Python"])

    func assemble(_ source: String) -> JobExtraction {
        JobExtractor().assemble(identity: nil, eligibility: nil, requirements: nil, points: points, source: source)
    }

    let bullets = """
    • 1-3 years building AI applications
    • Hands-on experience with leading AI models
    • Basic programming skills in Python
    """

    @Test("a posting that states no preference has every point required")
    func noPreferenceMeansRequired() {
        let result = assemble("Requirements\n" + bullets)
        #expect(result.preferredPoints.isEmpty)
        #expect(result.requiredPoints.count == 3)
    }

    @Test("skill names follow the same rule")
    func namesFollow() {
        let result = JobExtractor().assemble(
            identity: nil, eligibility: nil,
            requirements: JobRequirementsDraft(requiredSkills: ["Python"], preferredSkills: ["RAG"], responsibilities: []),
            source: "Requirements\n• Python\n• RAG")
        #expect(result.requiredSkills == ["Python", "RAG"])
        #expect(result.preferredSkills.isEmpty)
    }

    @Test("a posting that states a preference keeps the model's split", arguments: [
        "Nice to have", "Preferred qualifications", "Bonus points", "is a plus", "Desirable",
    ])
    func statedPreferenceIsKept(_ marker: String) {
        let result = assemble("Requirements\n" + bullets + "\n" + marker + ":\n• something else")
        #expect(result.preferredPoints.count == 2)
    }
}
