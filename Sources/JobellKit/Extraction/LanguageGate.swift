import Foundation
import FoundationModels
import NaturalLanguage

/// Decides whether the on-device model can read a posting at all, before any model call is made.
///
/// The model supports 23 languages and Indonesian is not among them. It does not answer badly on
/// an unsupported language, it refuses outright with `unsupportedLanguageOrLocale`, so eight of
/// the first fifteen real postings produced no output whatever. Detecting that here turns an
/// opaque mid-pipeline failure into a clear statement of what happened and why (brief 10).
///
/// The supported set is read from the framework rather than hardcoded, so this stays truthful if
/// Apple adds a language later.
public enum LanguageGate {
    /// Below this the detector is guessing, usually on short or heavily mixed text. A guess is
    /// not a good enough reason to refuse a posting, so the extraction is attempted and a real
    /// refusal surfaces from the model instead.
    static let minimumConfidence = 0.60

    public struct Detection: Sendable {
        public let languageCode: String?
        public let confidence: Double
        public let isSupported: Bool
        /// Human-readable language name for the message shown to the user.
        public let displayName: String
    }

    public static func detect(_ text: String) -> Detection {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)

        guard let dominant = recognizer.dominantLanguage else {
            return Detection(languageCode: nil, confidence: 0, isSupported: true,
                             displayName: "an undetected language")
        }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
        let code = dominant.rawValue
        let name = Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: code) ?? code

        // An uncertain guess is treated as supported so the model gets its chance.
        guard confidence >= minimumConfidence else {
            return Detection(languageCode: code, confidence: confidence, isSupported: true,
                             displayName: name)
        }
        return Detection(languageCode: code, confidence: confidence,
                         isSupported: modelSupports(code), displayName: name)
    }

    // MARK: - By line

    /// How much of a posting the model can read, judged line by line.
    ///
    /// Judging the whole text at once is swayed by whatever comes first. Reproduced on the user's
    /// report: one English posting read English 0.99 with Instagram's Indonesian interface text
    /// after it and Indonesian 1.00 with that text before it - and a screenshot is read top down,
    /// so the interface comes first. On set A, LOKER 3, 4, 9 and 10, 87-100% English, had been
    /// excluded that way.
    public struct Assessment: Sendable {
        /// Share of the judged letters in languages the model reads.
        public let supportedShare: Double
        /// The unreadable language with the most text, for the message when refusing.
        public let mainUnsupportedLanguage: String?
        /// Confidently unreadable lines of some length: set aside only if the model refuses the
        /// whole text. Not removed up front, because line detection misreads proper nouns -
        /// "Job description for AI Engineer at PT NUSA CITRA KELOLA" and "India • Delhi • Pune"
        /// both came back as Indonesian - and removing them would lose the title and a location.
        public let unsupportedLines: [String]
        let judgedLines: Int
        let whole: Detection

        public var isReadable: Bool { judgedLines == 0 ? whole.isSupported : supportedShare >= 0.5 }
        public var detection: Detection { whole }
    }

    /// A line is judged only with at least this many words and letters; shorter ones are counts,
    /// names and fragments the detector cannot place.
    static let judgedWords = 3, judgedLetters = 12
    /// Stricter again for a line that may be set aside.
    static let removableWords = 4, removableConfidence = 0.8

    public static func assess(_ text: String) -> Assessment {
        var readable = 0, unreadable = 0, judged = 0
        var byLanguage: [String: Int] = [:]
        var removable: [String] = []

        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let words = line.split(whereSeparator: \.isWhitespace).count
            let letters = line.filter(\.isLetter).count
            guard words >= judgedWords, letters >= judgedLetters else { continue }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(line)
            guard let language = recognizer.dominantLanguage,
                  let confidence = recognizer.languageHypotheses(withMaximum: 1)[language],
                  confidence >= minimumConfidence else { continue }
            judged += 1
            if modelSupports(language.rawValue) {
                readable += letters
            } else {
                unreadable += letters
                byLanguage[language.rawValue, default: 0] += letters
                if words >= removableWords, confidence >= removableConfidence { removable.append(line) }
            }
        }

        let total = readable + unreadable
        let main = byLanguage.max { $0.value < $1.value }.map {
            Locale(identifier: "en_US_POSIX").localizedString(forLanguageCode: $0.key) ?? $0.key
        }
        return Assessment(
            supportedShare: total == 0 ? 1 : Double(readable) / Double(total),
            mainUnsupportedLanguage: main, unsupportedLines: removable,
            judgedLines: judged, whole: detect(text))
    }

    /// The text without the given lines, everything else in its original order.
    public static func removing(_ lines: [String], from text: String) -> String {
        let drop = Set(lines)
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !drop.contains(String($0)) }
            .joined(separator: "\n")
    }

    /// Compares at the language-code level: the model lists regional variants such as en-Latn-US
    /// and en-Latn-GB, and a posting is not tied to either.
    static func modelSupports(_ code: String) -> Bool {
        if let codes = ModelSessions.languageCodes { return codes.contains(code) }
        return SystemLanguageModel.default.supportedLanguages.contains {
            $0.languageCode?.identifier == code
        }
    }
}
