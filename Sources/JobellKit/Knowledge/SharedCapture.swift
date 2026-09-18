import Foundation

/// A posting analysed in the share sheet, waiting for the app (brief 18, decision 6).
///
/// A share extension may not open its app, so the handoff is a file in the app group: the share
/// sheet writes it after analysing, and the app, next time it comes forward, loads it into the
/// Posting tab and removes it. Only text crosses - the screenshots were read and discarded in the
/// extension, as brief 18 asks.
public struct SharedCapture: Codable, Sendable {
    public var postingText: String
    public var kind: String
    public var extraction: JobExtraction
    public var refusedStages: [String]
    public var tracked: Bool
    public var sharedAt: Date

    public init(postingText: String, kind: String, extraction: JobExtraction, refusedStages: [String],
                tracked: Bool = false, sharedAt: Date = Date()) {
        self.postingText = postingText
        self.kind = kind
        self.extraction = extraction
        self.refusedStages = refusedStages
        self.tracked = tracked
        self.sharedAt = sharedAt
    }

    public var result: JobExtractor.Result {
        JobExtractor.Result(extraction: extraction, timings: .init(), refusedStages: refusedStages)
    }

    /// Beside the store, in the group container both processes can reach.
    public static func inboxURL(beside store: URL = KnowledgeStore.defaultURL()) -> URL {
        store.deletingLastPathComponent().appendingPathComponent("shared-capture.json")
    }

    /// One capture at a time: a newer share replaces an unopened older one, which is what the
    /// user just asked about.
    public func save(to url: URL = SharedCapture.inboxURL()) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Reads and removes the waiting capture, so it is loaded exactly once.
    public static func take(from url: URL = SharedCapture.inboxURL()) -> SharedCapture? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SharedCapture.self, from: data)
    }
}
