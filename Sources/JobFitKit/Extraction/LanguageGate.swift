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

    /// Compares at the language-code level: the model lists regional variants such as en-Latn-US
    /// and en-Latn-GB, and a posting is not tied to either.
    static func modelSupports(_ code: String) -> Bool {
        SystemLanguageModel.default.supportedLanguages.contains {
            $0.languageCode?.identifier == code
        }
    }
}
