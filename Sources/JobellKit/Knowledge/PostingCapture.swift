import CryptoKit
import Foundation

/// Turns an analysed posting into a record the widget can show (brief 13, 17).
///
/// The gap this closes: extraction produced a `JobExtraction` that lived only as long as the
/// screen showing it, so nothing analysed in the app ever reached the store the widget reads.
///
/// Nothing here consults the model. Every field is carried across or left absent, because the
/// two values the widget puts in front of the user - a company name and a deadline - are
/// exactly the two a plausible guess would corrupt without looking wrong (brief 0.1).
public enum PostingCapture {
    /// A fingerprint of the posting text, so the same posting analysed twice updates one row
    /// rather than accumulating copies.
    ///
    /// Whitespace is collapsed before hashing: text pasted from the same page twice differs in
    /// line breaks far more often than in content.
    public static func identifier(forSource text: String) -> String {
        let normalized = text
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    /// Builds the record. Does not save it: tracking is a decision the user makes, so the caller
    /// holds this until they take it (brief 0.5).
    ///
    /// - Parameter sourceKind: how the posting arrived - "paste", "screenshot" or "url" - kept so
    ///   a surprising record can be traced back to the path that produced it.
    public static func record(
        from extraction: JobExtraction, source: String, sourceKind: String,
        refusedStages: [String] = []
    ) -> StoredJobPosting {
        StoredJobPosting(
            id: identifier(forSource: source),
            source: sourceKind,
            title: extraction.title ?? "",
            company: extraction.company ?? "",
            applyDeadline: extraction.applyDeadline,
            applyURL: extraction.applyURL,
            eligibilityOutcome: extraction.eligibilityDecision.outcome.rawValue,
            postingText: source,
            analysis: try? JSONEncoder().encode(StoredAnalysis(extraction: extraction, refusedStages: refusedStages)),
            capturedOn: thisDevice)
    }

    #if os(macOS)
    public static let thisDevice = "Mac"
    #else
    public static let thisDevice = "iPhone"
    #endif

    struct StoredAnalysis: Codable {
        let extraction: JobExtraction
        let refusedStages: [String]
    }

    /// The saved posting as the app loads it. nil when the row predates stored analyses: there is
    /// then nothing to show but a title, and reading it again needs text that was never kept.
    static func capture(from posting: StoredJobPosting, appliedOrTracked tracked: Bool) -> SharedCapture? {
        guard let data = posting.analysis,
              let stored = try? JSONDecoder().decode(StoredAnalysis.self, from: data)
        else { return nil }
        return SharedCapture(
            postingText: posting.postingText, kind: posting.source,
            extraction: stored.extraction, refusedStages: stored.refusedStages,
            tracked: tracked, sharedAt: posting.capturedAt)
    }
}
