import Foundation

/// Fetches a posting from a URL the user pasted (brief 8, optional input path).
///
/// The only network call the analysis path can make, and brief 0.4 constrains it: the user's own
/// documents never travel, and the fetch happens once, for one address, after the user has been
/// shown the host and agreed to it. Consent is the caller's to obtain - this type refuses to be
/// the place that decides - and `describeRequest` exists so the caller can say what it is about
/// to do in words rather than paraphrasing.
public enum PostingFetcher {
    public enum FetchError: Error, LocalizedError {
        case notAWebAddress(String)
        case insecure(String)
        case httpStatus(Int)
        case emptyAfterStripping

        public var errorDescription: String? {
            switch self {
            case .notAWebAddress(let text):
                return "\(text) is not a web address."
            case .insecure(let host):
                return "\(host) would be fetched over plain http, which is not encrypted. Paste the text instead."
            case .httpStatus(let code):
                return "The site answered with status \(code)."
            case .emptyAfterStripping:
                return "That page carried no readable text. It may need JavaScript; paste the text instead."
            }
        }
    }

    /// The host, for a consent prompt that names where the request would go.
    public static func host(of text: String) throws -> String {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), let host = url.host()
        else { throw FetchError.notAWebAddress(text) }
        guard scheme == "https" else { throw FetchError.insecure(host) }
        return host
    }

    public static func fetch(_ text: String) async throws -> String {
        _ = try host(of: text)
        let url = URL(string: text.trimmingCharacters(in: .whitespaces))!
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchError.httpStatus(http.statusCode)
        }
        let text = strippingMarkup(String(decoding: data, as: UTF8.self))
        guard text.count > 40 else { throw FetchError.emptyAfterStripping }
        return text
    }

    /// Turns a page into the text a reader would see.
    ///
    /// Script and style bodies are dropped whole rather than tag by tag, because their contents
    /// are not prose and would otherwise reach the model as thousands of tokens of noise inside
    /// a 4096-token budget.
    static func strippingMarkup(_ html: String) -> String {
        var text = html

        // The (?s) prefix on each pattern below is not decoration: without it "." stops at a
        // newline, so only single-line scripts were removed and every real one survived. A live
        // page leaked its loader call and a cookie banner into the model's 4096-token budget.
        // It has to be written into the pattern, because dot-matches-all is an
        // NSRegularExpression option and this API takes String.CompareOptions.
        let across: String.CompareOptions = [.regularExpression, .caseInsensitive]

        // Chrome, not content. A site's own navigation put "Go to Locations", "Go to
        // Departments" and "Go-to-Market" in front of the model, which then reported Go as a
        // required skill for a posting that never mentions it.
        for tag in ["script", "style", "head", "noscript", "nav", "header", "footer", "aside", "form"] {
            text = text.replacingOccurrences(
                of: "(?s)<\(tag)[^>]*>.*?</\(tag)>", with: " ", options: across)
        }

        // When a page says where its content is, believe it and drop the rest of the site.
        for tag in ["main", "article"] {
            if let range = text.range(of: "(?s)<\(tag)[^>]*>.*?</\(tag)>", options: across) {
                text = String(text[range])
                break
            }
        }
        // Block-level tags become line breaks so requirement lists survive as separate lines.
        text = text.replacingOccurrences(
            of: "</(p|div|li|tr|h[1-6])>|<br[^>]*>", with: "\n",
            options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)

        for (entity, character) in [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "'"), ("&mdash;", "-"),
        ] {
            text = text.replacingOccurrences(of: entity, with: character, options: .caseInsensitive)
        }

        return text
            .split(separator: "\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
