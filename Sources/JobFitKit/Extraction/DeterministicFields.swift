import Foundation

/// Fields pulled out by rule rather than by model (brief 10: run deterministic filters first
/// for things that really are deterministic - salary ranges, dates, URLs).
/// Eligibility is deliberately *not* here; it is the documented exception (brief 12).
public struct DeterministicFields: Sendable {
    public let salaryMin: Int?
    public let salaryMax: Int?
    public let currency: String?
    public let salaryPeriod: SalaryPeriod
    public let applyDeadline: String?
    public let applyURL: String?
}

public enum DeterministicExtractor {
    private static let currencySymbols: [(String, String)] = [
        ("$", "USD"), ("€", "EUR"), ("£", "GBP"), ("Rp", "IDR"), ("₹", "INR"), ("¥", "JPY"),
    ]
    private static let currencyCodes = ["USD", "EUR", "GBP", "IDR", "SGD", "AUD", "CAD", "INR", "JPY", "CHF"]

    public static func extract(from text: String) -> DeterministicFields {
        let (min, max, currency) = salaryRange(in: text)
        return DeterministicFields(
            salaryMin: min,
            salaryMax: max,
            currency: currency,
            salaryPeriod: min == nil ? .unspecified : salaryPeriod(in: text),
            applyDeadline: deadline(in: text),
            applyURL: firstURL(in: text)
        )
    }

    // MARK: - Salary

    /// Matches "$120,000 - $160,000", "120k-160k USD", "IDR 15.000.000 - 20.000.000".
    /// A single figure yields min only; the max stays nil rather than being duplicated.
    static func salaryRange(in text: String) -> (Int?, Int?, String?) {
        let currency = detectCurrency(in: text)
        let pattern = #"(?<![\d.,])(\d{1,3}(?:[.,]\d{3})+|\d{2,7})\s*([kK])?\s*(?:-|–|—|to)\s*(?:[$€£¥₹]|Rp)?\s*(\d{1,3}(?:[.,]\d{3})+|\d{2,7})\s*([kK])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (nil, nil, currency) }
        let range = NSRange(text.startIndex..., in: text)

        for match in regex.matches(in: text, range: range) {
            guard let low = amount(text, match, value: 1, suffix: 2),
                  let high = amount(text, match, value: 3, suffix: 4),
                  high >= low
            else { continue }
            // Reject year ranges ("2019 - 2023") and experience ranges ("3 - 5 years").
            guard low >= 1000 || high >= 1000 else { continue }
            guard !(low > 1900 && high < 2100 && low < 2100) else { continue }
            return (low, high, currency)
        }
        return (nil, nil, currency)
    }

    private static func amount(_ text: String, _ match: NSTextCheckingResult, value: Int, suffix: Int) -> Int? {
        guard let valueRange = Range(match.range(at: value), in: text) else { return nil }
        let digits = text[valueRange].replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "")
        guard var number = Int(digits) else { return nil }
        if let suffixRange = Range(match.range(at: suffix), in: text), !text[suffixRange].isEmpty {
            number *= 1000
        }
        return number
    }

    /// Postings state the period next to the figure: "$141K/yr", "Rp 15.000.000 per bulan".
    /// Recorded as written, never converted (brief 0.1).
    static func salaryPeriod(in text: String) -> SalaryPeriod {
        let patterns: [(SalaryPeriod, String)] = [
            (.hourly, #"(?:/\s*|per\s+|an?\s+)(?:hour|hr|jam)\b"#),
            (.daily, #"(?:/\s*|per\s+|an?\s+)(?:day|hari)\b"#),
            (.weekly, #"(?:/\s*|per\s+|an?\s+)(?:week|wk|minggu)\b"#),
            (.monthly, #"(?:/\s*|per\s+|an?\s+)(?:month|mo|bulan)\b|\bmonthly\b|\bbulanan\b"#),
            (.yearly, #"(?:/\s*|per\s+|an?\s+)(?:year|yr|annum|tahun)\b|\b(?:annual(?:ly)?|yearly|tahunan|p\.a\.)\b"#),
        ]
        for (period, pattern) in patterns
        where text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return period
        }
        return .unspecified
    }

    private static func detectCurrency(in text: String) -> String? {
        let upper = text.uppercased()
        for code in currencyCodes where upper.contains(code) { return code }
        for (symbol, code) in currencySymbols where text.contains(symbol) { return code }
        return nil
    }

    // MARK: - Deadline

    /// Only accepts a date that is explicitly tied to applying. Rolling postings have no
    /// deadline, and inventing one would breach brief 0.1 and 13.
    static func deadline(in text: String) -> String? {
        let pattern = #"(?:appl(?:y|ications?)\s+(?:by|before|close[sd]?(?:\s+on)?|deadline)|deadline|closing date)[^\n]{0,40}?(\d{4}-\d{2}-\d{2}|\d{1,2}\s+\w+\s+\d{4}|\w+\s+\d{1,2},?\s+\d{4})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return isoDate(from: String(text[range]))
    }

    private static func isoDate(from raw: String) -> String? {
        if raw.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return raw }
        let formats = ["d MMMM yyyy", "d MMM yyyy", "MMMM d, yyyy", "MMM d, yyyy", "MMMM d yyyy", "MMM d yyyy"]
        for format in formats {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = TimeZone(identifier: "UTC")
            parser.dateFormat = format
            if let date = parser.date(from: raw) {
                let out = DateFormatter()
                out.locale = Locale(identifier: "en_US_POSIX")
                out.timeZone = TimeZone(identifier: "UTC")
                out.dateFormat = "yyyy-MM-dd"
                return out.string(from: date)
            }
        }
        return nil
    }

    // MARK: - Apply URL

    static func firstURL(in text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let match = detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        return match?.url?.absoluteString
    }
}
