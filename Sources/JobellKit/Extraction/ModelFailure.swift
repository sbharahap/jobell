import FoundationModels

/// What went wrong in a model call, read the same way on iOS/macOS 26 and 27.
///
/// OS27 reports refusals and limits as `LanguageModelError` and deprecates the
/// `GenerationError` cases this app was written against. Measured on macOS 27 on 2026-09-28: a
/// posting too long for the model threw `LanguageModelError` ("Content contains 10856 tokens,
/// which exceeds the maximum allowed context size of 8192"), and not one of the five handlers
/// that split a long posting or trim evidence recognised it. Every handler asks here instead.
enum ModelFailure: Equatable {
    /// The prompt did not fit. The sizes are known on OS27 and not on OS26.
    case contextOverflow(contextSize: Int?, tokenCount: Int?)
    case unsupportedLanguage
    /// The safety system declined: a guardrail violation or a refusal.
    case guardrail
    case other

    static func classify(_ error: Error) -> ModelFailure {
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *), let failure = error as? LanguageModelError {
            switch failure {
            case .contextSizeExceeded(let exceeded):
                return .contextOverflow(contextSize: exceeded.contextSize, tokenCount: exceeded.tokenCount)
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .guardrailViolation, .refusal: return .guardrail
            default: return .other
            }
        }
        if let failure = error as? LanguageModelSession.GenerationError {
            switch failure {
            case .exceededContextWindowSize: return .contextOverflow(contextSize: nil, tokenCount: nil)
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .guardrailViolation, .refusal: return .guardrail
            default: return .other
            }
        }
        return .other
    }

    var isContextOverflow: Bool {
        if case .contextOverflow = self { return true }
        return false
    }
}
