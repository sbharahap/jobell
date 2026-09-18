import Foundation

/// The public job boards brief 11 names, each with the terms it attaches.
public enum FeedSource: String, Codable, Sendable, CaseIterable {
    case remoteOK, remotive, weWorkRemotely

    /// As each board asks to be credited. Remote OK: "please DO use our name Remote OK".
    public var name: String {
        switch self {
        case .remoteOK: "Remote OK"
        case .remotive: "Remotive"
        case .weWorkRemotely: "We Work Remotely"
        }
    }

    var endpoint: URL {
        switch self {
        case .remoteOK: URL(string: "https://remoteok.com/api")!
        case .remotive: URL(string: "https://remotive.com/api/remote-jobs")!
        case .weWorkRemotely: URL(string: "https://weworkremotely.com/remote-jobs.rss")!
        }
    }

    /// Remotive's notice: "you only need to GET Remotive job data through this API a couple of
    /// times a day (we advise max. 4 times a day)". The others state no limit; an hour keeps a
    /// user pressing the button repeatedly from hammering them anyway.
    var minimumInterval: TimeInterval {
        self == .remotive ? 6 * 3600 : 3600
    }
}

public struct FeedPosting: Codable, Sendable, Hashable {
    public let source: FeedSource
    public let id: String
    public let title: String
    public let company: String
    /// As the board states it, never interpreted: whether it admits the user is the analysis's
    /// question, not the list's (decision 1).
    public let location: String
    /// The listing on the board. Both Remote OK and Remotive require a link back to it.
    public let url: URL
    public let publishedAt: Date?
    public let descriptionText: String

    public init(source: FeedSource, id: String, title: String, company: String, location: String,
                url: URL, publishedAt: Date?, descriptionText: String) {
        self.source = source; self.id = id; self.title = title; self.company = company
        self.location = location; self.url = url; self.publishedAt = publishedAt
        self.descriptionText = descriptionText
    }

    public var listID: String { "\(source.rawValue)-\(id)" }

    /// The text handed to analysis. The source line is part of it, so the credit and the link
    /// back travel with the posting wherever it is shown.
    public var postingText: String {
        var lines = [title, company]
        if !location.isEmpty { lines.append("Location: \(location)") }
        lines.append("Source: \(source.name) \(url.absoluteString)")
        return lines.joined(separator: "\n") + "\n\n" + descriptionText
    }
}

/// Which titles belong to the user's field (decision 7: AI/ML Engineer, Applied AI Engineer,
/// Data Scientist / Data Analyst, and what is closely related).
///
/// Matched on the role title alone. The first attempt looked for "AI" in titles and tags and, on
/// the real feeds, caught "Social Comms", "Business Development" and "Human Resources Specialist"
/// through Remote OK's tags, a "Course Director UX UI and AI", and "Head of Operations @ Koast.ai"
/// through a company's domain. A field term now has to come with a role word.
public enum RoleMatcher {
    static let dataRoles = #"\b(data\s+scien(ce|tist)s?|data\s+analy(st|sts|tics)|analytics\s+engineer)\b"#
    static let fieldTerms = #"\b(machine\s+learning|deep\s+learning|ml|mlops|ai|artificial\s+intelligence|genai|gen\s+ai|generative\s+ai|llms?|nlp|natural\s+language|computer\s+vision)\b"#
    static let roleWords = #"\b(engineers?|scientists?|analysts?|researchers?|developers?|architects?|specialists?)\b"#

    public static func matches(title: String) -> Bool {
        // A dotted word is a domain or a file, not a role: "Koast.ai" says nothing about the job.
        let cleaned = title.split(whereSeparator: \.isWhitespace)
            .filter { !$0.dropLast().contains(".") || $0.hasSuffix(".") }
            .joined(separator: " ")
        func has(_ pattern: String) -> Bool {
            cleaned.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return has(dataRoles) || (has(fieldTerms) && has(roleWords))
    }
}

enum FeedParser {
    static func remoteOK(_ data: Data) throws -> [FeedPosting] {
        let array = (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        // The first element is Remote OK's legal notice, not a job.
        return array.compactMap { item in
            guard let title = item["position"] as? String,
                  let link = (item["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return FeedPosting(
                source: .remoteOK, id: "\(item["id"] ?? title)", title: repaired(title),
                company: repaired(item["company"] as? String ?? ""),
                location: repaired(item["location"] as? String ?? ""),
                url: link, publishedAt: (item["date"] as? String).flatMap(isoDate),
                descriptionText: repaired(PostingFetcher.strippingMarkup(item["description"] as? String ?? "")))
        }
    }

    static func remotive(_ data: Data) throws -> [FeedPosting] {
        let root = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return ((root["jobs"] as? [[String: Any]]) ?? []).compactMap { job in
            guard let title = job["title"] as? String,
                  let link = (job["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return FeedPosting(
                source: .remotive, id: "\(job["id"] ?? title)", title: title,
                company: job["company_name"] as? String ?? "",
                location: job["candidate_required_location"] as? String ?? "",
                url: link, publishedAt: (job["publication_date"] as? String).flatMap(localDate),
                descriptionText: PostingFetcher.strippingMarkup(job["description"] as? String ?? ""))
        }
    }

    static func weWorkRemotely(_ data: Data) throws -> [FeedPosting] {
        let reader = RSSReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw parser.parserError ?? CocoaError(.fileReadCorruptFile) }
        return reader.items.compactMap { item in
            guard let raw = item["title"], let link = item["link"].flatMap(URL.init(string:)) else { return nil }
            // "Company: Position". Split at the first colon only; positions contain colons too.
            let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let (company, title) = parts.count == 2 ? (parts[0], parts[1]) : ("", raw)
            return FeedPosting(
                source: .weWorkRemotely, id: item["guid"] ?? link.absoluteString, title: title, company: company,
                location: item["region"] ?? "", url: link, publishedAt: item["pubDate"].flatMap(rfc822Date),
                descriptionText: PostingFetcher.strippingMarkup(item["description"] ?? ""))
        }
    }

    /// Undoes text encoded to UTF-8 twice.
    ///
    /// Remote OK's feed carries some fields that way: a Dubai location arrived as "Ø¯Ø¨Ù". Read
    /// back as Latin-1 bytes and decoded as UTF-8, it is "دبي". Applied only when every character
    /// fits in Latin-1, one of the telltale lead characters is present, and the result decodes
    /// cleanly - so correct text, including real accented names, is left alone.
    static func repaired(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { "ÃÂØÙÐÑâ".unicodeScalars.contains($0) }),
              text.unicodeScalars.allSatisfy({ $0.value <= 0xFF }),
              let bytes = text.data(using: .isoLatin1),
              let fixed = String(data: bytes, encoding: .utf8)
        else { return text }
        return fixed
    }

    static func isoDate(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }

    /// Remotive writes "2026-09-14T11:24:31" with no zone.
    static func localDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: text) ?? isoDate(text)
    }

    static func rfc822Date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter.date(from: text)
    }
}

private final class RSSReader: NSObject, XMLParserDelegate {
    var items: [[String: String]] = []
    private var current: [String: String]?
    private var buffer = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { current = [:] }
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        buffer += String(decoding: block, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item", let current { items.append(current); self.current = nil; return }
        current?[name] = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Fetches the boards on demand (decision 7) and keeps what matches the user's field.
public enum JobFeed {
    public struct Outcome: Sendable {
        public let postings: [FeedPosting]
        /// A board that failed is named, and the others still show (brief 10).
        public let problems: [String]
    }

    public static func find(now: Date = Date()) async -> Outcome {
        var found: [FeedPosting] = []
        var problems: [String] = []
        await withTaskGroup(of: (FeedSource, Result<[FeedPosting], Error>).self) { group in
            for source in FeedSource.allCases {
                group.addTask { (source, await fetch(source, now: now)) }
            }
            for await (source, result) in group {
                switch result {
                case .success(let postings): found += postings
                case .failure(let error): problems.append("\(source.name) could not be reached: \(error.localizedDescription)")
                }
            }
        }
        let relevant = unique(found.filter { RoleMatcher.matches(title: $0.title) })
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return Outcome(postings: relevant, problems: problems)
    }

    /// Cached per board, so a board's own request limit is kept however often the button is pressed.
    static func fetch(_ source: FeedSource, now: Date) async -> Result<[FeedPosting], Error> {
        let cacheURL = cacheDirectory().appendingPathComponent("\(source.rawValue).json")
        let cached = try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: cacheURL))
        if let cached, !mayFetch(source, lastFetched: cached.fetchedAt, now: now) {
            return .success(cached.postings)
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: source.endpoint)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let postings: [FeedPosting]
            switch source {
            case .remoteOK: postings = try FeedParser.remoteOK(data)
            case .remotive: postings = try FeedParser.remotive(data)
            case .weWorkRemotely: postings = try FeedParser.weWorkRemotely(data)
            }
            try? JSONEncoder().encode(Cache(fetchedAt: now, postings: postings)).write(to: cacheURL)
            return .success(postings)
        } catch {
            // A stale list beats none when the board is down, and it is still a real listing.
            if let cached { return .success(cached.postings) }
            return .failure(error)
        }
    }

    static func mayFetch(_ source: FeedSource, lastFetched: Date?, now: Date) -> Bool {
        guard let lastFetched else { return true }
        return now.timeIntervalSince(lastFetched) >= source.minimumInterval
    }

    /// The same job on two boards, matched on company and title with punctuation and company
    /// suffixes set aside. The first board's listing is kept, and it is the one linked to.
    static func unique(_ postings: [FeedPosting]) -> [FeedPosting] {
        var seen = Set<String>()
        return postings.filter { seen.insert(key($0)).inserted }
    }

    private static func key(_ posting: FeedPosting) -> String {
        let suffixes: Set<String> = ["inc", "llc", "ltd", "limited", "gmbh", "corp", "co"]
        func words(_ text: String) -> String {
            text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty && !suffixes.contains($0) }.joined(separator: " ")
        }
        return words(posting.company) + "|" + words(posting.title)
    }

    private struct Cache: Codable {
        let fetchedAt: Date
        let postings: [FeedPosting]
    }

    private static func cacheDirectory() -> URL {
        let directory = KnowledgeStore.defaultURL().deletingLastPathComponent().appendingPathComponent("feed-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
