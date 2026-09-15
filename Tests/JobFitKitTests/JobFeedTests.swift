import Foundation
import Testing
@testable import JobFitKit

/// "Find new postings" (brief 11, decision 7), tested against samples of the real feeds.
@Suite("Job feeds")
struct JobFeedTests {
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent(name))
    }

    @Test("RemoteOK's array is read, skipping its leading legal notice")
    func remoteOK() throws {
        let postings = try FeedParser.remoteOK(fixture("remoteok-sample.json"))
        #expect(postings.count == 3)
        let first = try #require(postings.first)
        #expect(first.title == "AI Engineer Data APIs")
        #expect(first.source == .remoteOK)
        #expect(first.url.absoluteString.contains("remoteok.com") || first.url.absoluteString.contains("remoteOK.com"))
        #expect(!first.descriptionText.contains("<"))
    }

    @Test("Remotive's jobs are read with their stated location")
    func remotive() throws {
        let postings = try FeedParser.remotive(fixture("remotive-sample.json"))
        #expect(postings.count == 3)
        #expect(postings.contains { $0.title == "AI Response Evaluator" })
        #expect(postings.allSatisfy { $0.source == .remotive && $0.url.host()?.contains("remotive.com") == true })
        #expect(postings.first?.location == "Worldwide")
    }

    /// We Work Remotely titles are "Company: Position"; the company must not be read as the role.
    @Test("We Work Remotely items split company from position")
    func weWorkRemotely() throws {
        let postings = try FeedParser.weWorkRemotely(fixture("wwr-sample.rss"))
        #expect(postings.count == 3)
        let pinterest = try #require(postings.first { $0.company == "Pinterest" })
        #expect(pinterest.title == "Data Scientist II, ML Infrastructure")
        #expect(pinterest.location == "Anywhere in the World")
        #expect(pinterest.publishedAt != nil)
        #expect(!pinterest.descriptionText.contains("&lt;"))
    }

    /// Titles from the real feeds. The first attempt matched "AI" in titles and tags, and caught
    /// social media, sales, HR, a course director and a company whose domain ends in .ai.
    @Test("role titles in the user's field match", arguments: [
        "AI Engineer Data APIs", "Data Analyst", "Data Scientist II, ML Infrastructure",
        "AI Engineer - FDE (Forward Deployed Engineer)", "Senior Machine Learning Engineer",
        "Applied AI Engineer", "MLOps Engineer", "NLP Research Scientist", "Senior Backend Engineer Build AI Agents",
        "Computer Vision Engineer", "LLM Engineer", "Data Science Lead",
    ])
    func fieldTitlesMatch(_ title: String) {
        #expect(RoleMatcher.matches(title: title))
    }

    @Test("titles outside the field do not, even when they say AI", arguments: [
        "Social Comms", "Business Development", "Human Resources Specialist",
        "Course Director UX UI and AI", "Head of Operations @ Koast.ai", "AI Transformation Owner, Product & Design",
        "Technical Product Lead AI Finance App", "Business Insurance Account Executive", "Remote Office Assistant",
    ])
    func otherTitlesDoNot(_ title: String) {
        #expect(!RoleMatcher.matches(title: title))
    }

    /// The same job on two boards is one row, and both sources stay credited.
    @Test("a posting listed on two boards is shown once")
    func duplicatesAcrossBoards() {
        let a = FeedPosting(source: .remoteOK, id: "1", title: "AI Engineer", company: "Acme, Inc.", location: "",
                            url: URL(string: "https://remoteok.com/a")!, publishedAt: Date(), descriptionText: "x")
        let b = FeedPosting(source: .weWorkRemotely, id: "2", title: "AI engineer", company: "Acme Inc", location: "",
                            url: URL(string: "https://weworkremotely.com/b")!, publishedAt: Date(), descriptionText: "x")
        #expect(JobFeed.unique([a, b]).count == 1)
    }

    /// Remotive asks for at most four requests a day. A second press inside six hours reuses
    /// what the first one fetched.
    @Test("Remotive is not fetched again within six hours")
    func remotiveIsRateLimited() {
        let now = Date()
        #expect(!JobFeed.mayFetch(.remotive, lastFetched: now.addingTimeInterval(-3600), now: now))
        #expect(JobFeed.mayFetch(.remotive, lastFetched: now.addingTimeInterval(-7 * 3600), now: now))
        #expect(JobFeed.mayFetch(.remotive, lastFetched: nil, now: now))
    }

    /// Seen live: a Remote OK location arrived double-encoded.
    @Test("text encoded twice is repaired, and correct text is left alone")
    func mojibakeIsRepaired() {
        // Built the way the corruption happens: UTF-8 bytes read as Latin-1. Typing the garbled
        // text in by hand loses the invisible control characters it contains.
        let original = "دبي, الإمارات العربية المتحدة"
        let garbled = String(data: original.data(using: .utf8)!, encoding: .isoLatin1)!
        #expect(FeedParser.repaired(garbled) == original)
        #expect(FeedParser.repaired("São Paulo, Brazil") == "São Paulo, Brazil")
        #expect(FeedParser.repaired("Zürich") == "Zürich")
        #expect(FeedParser.repaired("Kuala Lumpur") == "Kuala Lumpur")
    }

    /// Both boards' terms: link back to the listing and name them as the source.
    @Test("a loaded posting names its source and links back to the listing")
    func attribution() {
        let posting = FeedPosting(source: .remoteOK, id: "1", title: "AI Engineer", company: "Acme", location: "Worldwide",
                                  url: URL(string: "https://remoteok.com/remote-jobs/1")!, publishedAt: nil,
                                  descriptionText: "We need Python.")
        #expect(posting.postingText.contains("Source: Remote OK"))
        #expect(posting.postingText.contains("https://remoteok.com/remote-jobs/1"))
        #expect(posting.postingText.contains("We need Python."))
        #expect(posting.source.name == "Remote OK")
    }
}
