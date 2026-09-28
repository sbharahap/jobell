import FoundationModels

/// Where every model session in the pipeline comes from.
///
/// One place, so an experiment can put another model behind exactly the same stages, prompts
/// and validators, and the comparison measures the model rather than a second pipeline. Only
/// the command line sets `factory`, to measure another model; the apps never do, and use the
/// system model.
public enum ModelSessions {
    nonisolated(unsafe) public static var factory: (@Sendable (String) -> LanguageModelSession)?
    /// Named in eval output, so a report says which model produced it.
    nonisolated(unsafe) public static var modelName = "apple-system"
    /// Language codes the model in use reads, when it is not the system model. The language gate
    /// asks the system model otherwise, which would refuse an Indonesian posting on behalf of a
    /// model that reads Indonesian.
    nonisolated(unsafe) public static var languageCodes: Set<String>?

    static func session(instructions: String) -> LanguageModelSession {
        factory?(instructions) ?? LanguageModelSession(instructions: instructions)
    }
}
