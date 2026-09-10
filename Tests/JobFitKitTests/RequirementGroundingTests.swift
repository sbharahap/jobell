import Foundation
import Testing
@testable import JobFitKit

/// Requirements the posting does not contain must not survive into the analysis (brief 0.1).
///
/// Measured on a real Pinterest posting: the model answered requiredSkills ["Go", "Kubernetes",
/// "machine learning"] for a page that never says Kubernetes at all, and says "Go" only inside
/// the site's own navigation - "Go to Locations", "Go-to-Market". Both would then have steered
/// resume tailoring toward skills the job never asked for. The confidence machinery labelled
/// them and kept them; nothing dropped them.
@Suite("Requirement grounding")
struct RequirementGroundingTests {
    private let posting = """
    Machine Learning Engineer at Pinterest.
    What we're looking for: 2+ years applying machine learning methods.
    End-to-end experience with data processing pipelines and big data technologies.
    """

    @Test("a requirement the posting never mentions is dropped")
    func inventedRequirementIsDropped() {
        let result = RequirementGrounding.keep(["machine learning", "Kubernetes"], in: posting)
        #expect(result.kept == ["machine learning"])
        #expect(result.dropped == ["Kubernetes"])
    }

    @Test("a requirement stated in the posting is kept")
    func statedRequirementSurvives() {
        #expect(RequirementGrounding.keep(["data processing pipelines"], in: posting).kept
            == ["data processing pipelines"])
    }

    /// Case and punctuation differ constantly between what the model writes and what the page
    /// says, and dropping a real requirement over a capital letter would be its own failure.
    @Test("case and punctuation do not decide it")
    func matchIgnoresCaseAndPunctuation() {
        #expect(RequirementGrounding.keep(["Machine-Learning"], in: posting).kept.count == 1)
    }

    /// A posting writes words a summary drops. Measured over 25 postings: "report defects" was
    /// thrown away because the posting says "report any defects", with every word present.
    @Test("small words between the requirement's own words do not break the match")
    func interveningWordsAreTolerated() {
        let source = "You will report any defects and maintain all of the appropriate records."
        #expect(RequirementGrounding.keep(["report defects"], in: source).kept.count == 1)
        #expect(RequirementGrounding.keep(["maintain the appropriate records"], in: source).kept.count == 1)
    }

    /// A verb tense is not an invention.
    @Test("a difference of tense does not drop a requirement")
    func tenseDoesNotDecideIt() {
        let source = "You will be reporting defects and managing the records."
        #expect(RequirementGrounding.keep(["report defects"], in: source).kept.count == 1)
        #expect(RequirementGrounding.keep(["manage records"], in: source).kept.count == 1)
    }

    /// The words must still appear near each other. Otherwise any requirement assembled from
    /// vocabulary scattered across the page would pass, which is the failure this exists to stop.
    @Test("words scattered across the posting do not count as a match")
    func scatteredWordsAreNotAMatch() {
        let result = RequirementGrounding.keep(["learning pipelines"], in: posting)
        #expect(result.kept.isEmpty)
        #expect(result.dropped == ["learning pipelines"])
    }

    /// The measured "Go" case, in miniature: a single word that occurs only in site chrome.
    /// Grounding alone cannot catch this, which is why the fetcher strips navigation. The test
    /// records the limit honestly rather than pretending it is covered.
    @Test("a single word present anywhere in the source is kept, chrome included")
    func singleWordInChromeIsALimit() {
        let withNav = "Go to Locations\n\n" + posting
        #expect(RequirementGrounding.keep(["Go"], in: withNav).kept == ["Go"])
        #expect(RequirementGrounding.keep(["Go"], in: posting).dropped == ["Go"])
    }

    @Test("an empty list stays empty")
    func emptyStaysEmpty() {
        #expect(RequirementGrounding.keep([], in: posting).kept.isEmpty)
    }

    /// End to end, on the shape of the real failure: assemble must not pass an invented skill on.
    @Test("assemble drops an invented skill and records it")
    func assembleDropsInvented() {
        let result = JobExtractor().assemble(
            identity: nil, eligibility: nil,
            requirements: JobRequirementsDraft(
                requiredSkills: ["Kubernetes", "machine learning"],
                preferredSkills: [], responsibilities: []),
            source: posting)
        #expect(result.requiredSkills == ["machine learning"])
        #expect(result.droppedRequirements == ["Kubernetes"])
    }
}

/// The fetcher has to hand the model the posting, not the website around it (brief 0.1).
@Suite("Fetched page cleanup")
struct FetchedPageCleanupTests {
    /// Regular expressions do not match across lines by default, so every multi-line script
    /// survived. A real page leaked "Grnhse.Iframe.load(6121450)" and a cookie banner into the
    /// text the model read, inside a 4096-token budget.
    @Test("a script spanning several lines is removed")
    func multilineScriptIsRemoved() {
        let html = """
        <body><script>
        var a = 1;
        Grnhse.Iframe.load(6121450)
        </script><p>We need Go.</p></body>
        """
        let text = PostingFetcher.strippingMarkup(html)
        #expect(text.contains("We need Go."))
        #expect(!text.contains("Grnhse"))
        #expect(!text.contains("var a"))
    }

    /// Where the navigation words came from.
    @Test("navigation and footer are dropped")
    func chromeIsDropped() {
        let html = """
        <body><nav>Go to Locations Go to Departments</nav>
        <main><p>We need Python.</p></main>
        <footer>Go-to-Market Solutions</footer></body>
        """
        let text = PostingFetcher.strippingMarkup(html)
        #expect(text.contains("We need Python."))
        #expect(!text.contains("Go to Locations"))
        #expect(!text.contains("Go-to-Market"))
    }

    /// When a page marks its content, read that and leave the rest of the site alone.
    @Test("a main element wins over the rest of the page")
    func mainElementIsPreferred() {
        let html = "<body><div>site chrome</div><main><p>Real posting.</p></main></body>"
        #expect(PostingFetcher.strippingMarkup(html) == "Real posting.")
    }
}
