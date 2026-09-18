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

    // MARK: - Closed notice

    /// Statements a page makes about this posting being closed. Each names the posting and says
    /// it is closed or filled, so "work closely with a closed-loop team" and "positions filled
    /// quickly, so apply early" do not count.
    static let closedPatterns = [
        #"\b(this|the)\s+(job|position|role|vacancy|opening|posting|job\s+post(ing)?)\s+(is|has\s+been)\s+(now\s+)?(closed|filled|expired|no\s+longer\s+available)"#,
        #"\bno\s+longer\s+accepting\s+applications\b"#,
        #"\bapplications?\s+(are|is|have\s+been)\s+(now\s+)?closed\b"#,
        #"\bplease\s+do\s+not\s+apply\b"#,
    ]

    /// The sentence in which the page says the posting is closed, quoted as written, or nil.
    ///
    /// Found on a RemoteOK page the user analysed and tailored a resume for: "This job post is
    /// closed and the position is probably filled. Please do not apply." Nothing in the app said
    /// so. Returned as the page's own words so the user sees what the site stated, not a summary.
    public static func closedNotice(in text: String) -> String? {
        var sentences: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var current = ""
            for character in line {
                current.append(character)
                if ".!?".contains(character) {
                    sentences.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                }
            }
            if !current.trimmingCharacters(in: .whitespaces).isEmpty {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
            }
        }
        return sentences.first { sentence in
            closedPatterns.contains {
                sentence.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
    }

    // MARK: - Salary

    /// Matches "$120,000 - $160,000", "120k-160k USD", "IDR 15.000.000 - 20.000.000".
    /// A single figure yields min only; the max stays nil rather than being duplicated.
    static func salaryRange(in text: String) -> (Int?, Int?, String?) {
        let pattern = #"(?<![\d.,])(\d{1,3}(?:[.,]\d{3})+|\d{2,7})\s*([kK])?\s*(?:-|–|—|to)\s*(?:[$€£¥₹]|Rp)?\s*(\d{1,3}(?:[.,]\d{3})+|\d{2,7})\s*([kK])?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (nil, nil, nil) }
        let range = NSRange(text.startIndex..., in: text)

        for match in regex.matches(in: text, range: range) {
            guard let low = amount(text, match, value: 1, suffix: 2),
                  let high = amount(text, match, value: 3, suffix: 4),
                  high >= low
            else { continue }
            // Reject year ranges ("2019 - 2023") and experience ranges ("3 - 5 years").
            guard low >= 1000 || high >= 1000 else { continue }
            guard !(low > 1900 && high < 2100 && low < 2100) else { continue }
            guard let matched = Range(match.range, in: text) else { continue }
            return (low, high, currency(beside: matched, in: text))
        }
        // No figure, no currency. Returning the page's currency here put "EUR" on set A postings
        // that state no pay at all, 20 of 40 (brief 0.1).
        return (nil, nil, nil)
    }

    /// How far either side of the figure a currency may sit. "$140,000 - $180,000" carries it
    /// inside the match; "120k - 160k CAD per year" a few characters after.
    private static let currencyReach = 16

    /// The currency written next to the figure, or nil.
    ///
    /// Only next to it. The first version searched the whole page, codes before symbols, as
    /// substrings - so "neural" (N-EUR-AL) made a dollar salary EUR, "academic" made it CAD, and
    /// a page naming a GBP payroll office labelled a USD range GBP. A figure with no currency
    /// beside it is left without one rather than given the page's.
    private static func currency(beside figure: Range<String.Index>, in text: String) -> String? {
        let start = text.index(figure.lowerBound, offsetBy: -currencyReach, limitedBy: text.startIndex)
            ?? text.startIndex
        let end = text.index(figure.upperBound, offsetBy: currencyReach, limitedBy: text.endIndex)
            ?? text.endIndex
        let window = String(text[start..<end])

        for (symbol, code) in currencySymbols where window.contains(symbol) {
            // "Rp" is letters, so it needs the same word boundary as a code.
            if symbol.first?.isLetter == true, !containsWord(symbol, in: window, caseSensitive: true) {
                continue
            }
            return code
        }
        for code in currencyCodes where containsWord(code, in: window, caseSensitive: false) {
            return code
        }
        return nil
    }

    private static func containsWord(_ word: String, in text: String, caseSensitive: Bool) -> Bool {
        var options: String.CompareOptions = [.regularExpression]
        if !caseSensitive { options.insert(.caseInsensitive) }
        return text.range(of: "(?<![A-Za-z])\(word)(?![A-Za-z])", options: options) != nil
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
