import Foundation
import FoundationModels
import Testing
@testable import JobellKit

/// Covers what an extraction reports when one of its three stages is refused (brief 0.1, 12).
///
/// The measured case: a 9015-character posting whose eligibility stage was refused three times
/// by the on-device safety system. Identity had already succeeded and requirements had not been
/// tried, and all of it was thrown away because one stage threw.
@Suite("Partial extraction")
struct PartialExtractionTests {
    private let identity = JobIdentityDraft(
        title: "AI Engineer", company: "Gojek", workplaceType: .onsite,
        remoteScope: .unspecified, country: "Indonesia", regionLabel: "",
        employmentType: .fullTime, seniority: .unspecified)
    private let requirements = JobRequirementsDraft(
        requiredSkills: ["Go"], preferredSkills: [], responsibilities: ["Ship things"])

    /// The whole point: work that succeeded is kept.
    @Test("a refused eligibility stage does not discard the other two")
    func refusedEligibilityKeepsTheRest() {
        let result = JobExtractor().assemble(
            identity: identity, eligibility: nil, requirements: requirements,
            source: "AI Engineer at Gojek. We need Go and someone to ship things.")
        #expect(result.title == "AI Engineer")
        #expect(result.company == "Gojek")
        #expect(result.requiredSkills == ["Go"])
    }

    /// A refusal is not a finding. It must not become "no visa requirement stated", which is
    /// what an unclear label would read as if the reason did not say otherwise.
    @Test("a refused eligibility stage is reported as needing review, not as a pass")
    func refusedEligibilityNeedsReview() {
        let result = JobExtractor().assemble(
            identity: identity, eligibility: nil, requirements: requirements,
            source: "AI Engineer at Gojek.")
        #expect(result.eligibilityDecision.outcome == .needsReview)
        #expect(result.eligibility == .unclear)
        #expect(result.eligibilityDecision.reason.contains("declined"))
        #expect(result.eligibilitySignals.isEmpty)
        #expect(result.confidenceByField["eligibility"] == .notFound)
    }

    @Test("a refused identity stage still yields the requirements")
    func refusedIdentityKeepsRequirements() {
        let result = JobExtractor().assemble(
            identity: nil, eligibility: nil, requirements: requirements,
            source: "We need Go and someone to ship things.")
        #expect(result.title == nil)
        #expect(result.company == nil)
        #expect(result.requiredSkills == ["Go"])
    }

    @Test("a refused requirements stage still yields the identity")
    func refusedRequirementsKeepsIdentity() {
        let result = JobExtractor().assemble(
            identity: identity, eligibility: nil, requirements: nil,
            source: "AI Engineer at Gojek.")
        #expect(result.title == "AI Engineer")
        #expect(result.requiredSkills.isEmpty)
        #expect(result.confidenceByField["requiredSkills"] == .notFound)
    }
}

/// The two language failures need opposite explanations (brief 10).
@Suite("Language failure messages")
struct LanguageFailureMessageTests {
    /// The measured falsehood: a posting the detector read as English at 80%, in a language the
    /// model does list, was told the model "does not read English".
    @Test("a model-side refusal does not blame the language")
    func modelRefusalDoesNotBlameTheLanguage() throws {
        let message = try #require(
            ExtractionError.modelRefusedLanguage(
                stage: "identity", detected: "English", confidence: 0.8, detectedIsListed: true
            ).errorDescription)
        #expect(message.contains("this particular text"))
        #expect(!message.contains("does not read that language"))
    }

    /// Measured on set A: an Indonesian posting detected at 56%, below the gate's threshold, was
    /// refused by the model and then described as being in a language "the model does list".
    @Test("a model-side refusal of an unlisted language does not claim the language is listed")
    func unlistedLanguageIsNotCalledListed() throws {
        let message = try #require(
            ExtractionError.modelRefusedLanguage(
                stage: "identity", detected: "Indonesian", confidence: 0.56, detectedIsListed: false
            ).errorDescription)
        #expect(!message.contains("does list"))
        #expect(message.contains("not one of the model's languages"))
    }

    @Test("a gate refusal does name the language")
    func gateRefusalNamesTheLanguage() throws {
        let message = try #require(
            ExtractionError.unsupportedLanguage(detected: "Croatian", confidence: 0.9)
                .errorDescription)
        #expect(message.contains("Croatian"))
        #expect(message.contains("does not read that language"))
    }

    @Test("an empty image list falls back cleanly to text-only extraction")
    func emptyImagesUsesText() async throws {
        let extractor = JobExtractor()
        await #expect(throws: ExtractionError.self) {
            _ = try await extractor.extract(from: "Too short", images: [])
        }
    }
}

/// Seen on the user's iPhone: "The on-device model is unavailable: modelNotReady".
@Suite("Model readiness messages")
struct ModelReadinessTests {
    @Test("each unavailable reason is explained in words, with what to do", arguments: [
        SystemLanguageModel.Availability.UnavailableReason.modelNotReady,
        .appleIntelligenceNotEnabled,
        .deviceNotEligible,
    ])
    func reasonsAreExplained(_ reason: SystemLanguageModel.Availability.UnavailableReason) {
        let text = ModelReadiness.explanation(for: reason)
        #expect(!text.contains("modelNotReady"))
        #expect(!text.contains("appleIntelligenceNotEnabled"))
        #expect(!text.contains("deviceNotEligible"))
        #expect(text.contains("still work"))
    }

    @Test("not ready says it is not the setting")
    func notReadyIsNotTheSetting() {
        #expect(ModelReadiness.explanation(for: .modelNotReady).contains("Apple Intelligence is on"))
    }
}
