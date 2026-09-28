import Foundation
import FoundationModels
import Testing
@testable import JobellKit

/// OS27 reports model failures as `LanguageModelError`; OS26 as `GenerationError`. Both have to
/// read the same, or a long posting stops being split on the newer system (measured 2026-09-28).
@Suite("Model failures on both systems")
struct ModelFailureTests {
    @Test("an OS27 overflow is an overflow, with its sizes")
    func os27Overflow() throws {
        guard #available(macOS 27.0, iOS 27.0, *) else { return }
        let error = LanguageModelError.contextSizeExceeded(
            .init(contextSize: 8192, tokenCount: 10856, debugDescription: "too long"))
        #expect(ModelFailure.classify(error) == .contextOverflow(contextSize: 8192, tokenCount: 10856))
        #expect(PostingWindows.isOverflow(error))
    }

    @Test("an OS26 overflow is still an overflow")
    func os26Overflow() {
        let error = LanguageModelSession.GenerationError.exceededContextWindowSize(.init(debugDescription: "too long"))
        #expect(ModelFailure.classify(error).isContextOverflow)
        #expect(PostingWindows.isOverflow(error))
    }

    @Test("OS27 refusals and language errors are read as such")
    func os27Refusals() {
        guard #available(macOS 27.0, iOS 27.0, *) else { return }
        #expect(ModelFailure.classify(LanguageModelError.guardrailViolation(.init(debugDescription: ""))) == .guardrail)
        #expect(ModelFailure.classify(LanguageModelError.refusal(.init(explanation: "", debugDescription: ""))) == .guardrail)
        #expect(ModelFailure.classify(LanguageModelError.unsupportedLanguageOrLocale(
            .init(languageCode: .init("id"), debugDescription: ""))) == .unsupportedLanguage)
    }

    @Test("anything else is not mistaken for a known failure")
    func otherErrors() {
        #expect(ModelFailure.classify(CocoaError(.fileNoSuchFile)) == .other)
        #expect(!PostingWindows.isOverflow(CocoaError(.fileNoSuchFile)))
    }
}
