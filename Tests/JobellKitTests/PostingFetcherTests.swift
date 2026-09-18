import Foundation
import Testing
@testable import JobellKit

/// Covers the one network path in the analysis flow (brief 0.4, 8).
@Suite("Posting fetch")
struct PostingFetcherTests {
    @Test("the host is reported so a consent prompt can name it")
    func hostIsReadable() throws {
        #expect(try PostingFetcher.host(of: "https://jobs.example.com/ai-engineer") == "jobs.example.com")
    }

    @Test("plain http is refused rather than silently upgraded")
    func httpIsRefused() {
        #expect(throws: PostingFetcher.FetchError.self) {
            try PostingFetcher.host(of: "http://jobs.example.com/x")
        }
    }

    @Test("text that is not a web address is refused")
    func garbageIsRefused() {
        #expect(throws: PostingFetcher.FetchError.self) {
            try PostingFetcher.host(of: "AI Engineer at Gojek")
        }
    }

    /// Script bodies are the bulk of a modern job page. Left in, they would consume the whole
    /// 4096-token context before the posting itself was read.
    @Test("script and style bodies are dropped whole")
    func scriptsAreDropped() {
        let html = "<html><head><title>x</title></head><body><script>var a = 1;</script><p>We need Go.</p><style>p{color:red}</style></body></html>"
        let text = PostingFetcher.strippingMarkup(html)
        #expect(text.contains("We need Go."))
        #expect(!text.contains("var a"))
        #expect(!text.contains("color:red"))
    }

    @Test("list items stay on separate lines")
    func listsKeepTheirShape() {
        let text = PostingFetcher.strippingMarkup("<ul><li>Go</li><li>Kafka</li></ul>")
        #expect(text == "Go\nKafka")
    }

    @Test("entities are decoded")
    func entitiesAreDecoded() {
        #expect(PostingFetcher.strippingMarkup("<p>R&amp;D&nbsp;team</p>") == "R&D team")
    }
}
