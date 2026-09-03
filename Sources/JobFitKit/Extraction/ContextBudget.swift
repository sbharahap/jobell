import Foundation
import FoundationModels

/// Checks that a prompt fits before it is sent (brief 10).
///
/// A carousel of screenshots can run to several thousand characters, and the on-device context
/// window is 4096 tokens shared between input and output. Overflowing it must fail with a clear
/// message, never by quietly dropping text: the work-authorization requirement that decides the
/// whole analysis is usually in the closing paragraph, so a truncated posting would not just be
/// incomplete, it would be wrong in the one way that matters most (brief 12).
public enum ContextBudget {
    /// Room left for the model's own answer. The identity draft is the largest of the three
    /// schemas and its filled-in form runs well under this.
    static let responseReserve = 700

    public struct Estimate: Sendable {
        public let instructions: Int
        public let prompt: Int
        public let schema: Int
        public let contextSize: Int
        public var used: Int { instructions + prompt + schema }
        public var fits: Bool { used + responseReserve <= contextSize }
    }

    /// Returns nil when the running OS predates the token-counting API, in which case the call
    /// proceeds and a genuine overflow surfaces as `exceededContextWindowSize` instead.
    public static func estimate(
        instructions: String,
        prompt: String,
        schema: GenerationSchema
    ) async -> Estimate? {
        guard #available(macOS 26.4, iOS 26.4, *) else { return nil }
        let model = SystemLanguageModel.default
        do {
            return Estimate(
                instructions: try await model.tokenCount(for: Instructions(instructions)),
                prompt: try await model.tokenCount(for: Prompt(prompt)),
                schema: try await model.tokenCount(for: schema),
                contextSize: model.contextSize
            )
        } catch {
            return nil
        }
    }
}
