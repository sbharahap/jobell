import Foundation

/// Derives per-field confidence by checking the model's answer back against the source text.
///
/// This is a code validator, not a prompt instruction (brief 0.1). Asking a 3B model to rate its
/// own certainty produces a number with nothing behind it; checking whether the value it returned
/// actually appears in the posting produces a signal that can be calibrated and measured (brief 7.2).
public enum SourceGrounding {
    /// Confidence for a value the model claims it read out of the posting.
    public static func forQuotedValue(_ value: String?, in source: String) -> Confidence {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .notFound
        }
        let haystack = normalize(source)
        let needle = normalize(value)
        if needle.isEmpty { return .notFound }
        if haystack.contains(needle) { return .confirmed }
        // OCR drops and mangles characters, so a title read off a screenshot often differs from
        // the posting by a character or two. Token overlap keeps that from reading as a fabrication.
        return tokenOverlap(needle, haystack) >= 0.75 ? .likely : .unclear
    }

    /// Confidence for the eligibility class, grounded in whether its quoted signals are real.
    /// A classification resting on sentences that are not in the posting is not trustworthy,
    /// which is the same rule brief 6 applies to skill evidence.
    public static func forEligibility(
        _ eligibility: WorkEligibility,
        signals: [String],
        in source: String
    ) -> Confidence {
        if eligibility == .unclear { return .notFound }
        guard !signals.isEmpty else { return .unclear }
        let grounded = signals.filter { forQuotedValue($0, in: source) != .unclear }.count
        if grounded == signals.count { return .confirmed }
        return grounded > 0 ? .likely : .unclear
    }

    /// Keeps only the quoted signals that really occur in the posting. A quote the model invented
    /// must never reach the user as justification for filtering a job out (brief 12).
    public static func keepGroundedSignals(_ signals: [String], in source: String) -> [String] {
        signals.filter { forQuotedValue($0, in: source) != .unclear }
    }

    static func normalize(_ text: String) -> String {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func tokenOverlap(_ needle: String, _ haystack: String) -> Double {
        let needleTokens = Set(needle.split(separator: " "))
        guard !needleTokens.isEmpty else { return 0 }
        let haystackTokens = Set(haystack.split(separator: " "))
        return Double(needleTokens.intersection(haystackTokens).count) / Double(needleTokens.count)
    }
}
