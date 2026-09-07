import Foundation
import FoundationModels

/// Judges a posting's requirements against the user's documents (brief 6).
///
/// One model call per requirement rather than one call for a list. Brief 4 and 6 both warn that
/// this model drops fields on large structs, and a list of judgements is exactly the shape that
/// goes wrong: it is long, repetitive, and every element looks like the last.
public struct SkillMatcher: Sendable {
    /// How many passages to put in front of the model per requirement.
    ///
    /// Measured rather than assumed. Recall@5 on the labelled queries is 0.673 and recall@10 is
    /// 0.837, and ten passages cost roughly 1,000 tokens against a budget of about 3,100 once
    /// instructions, schema and the answer are accounted for. Paying that for another 0.16 of
    /// recall is the easiest trade in the pipeline.
    public static let evidencePerSkill = 10

    let embedder: ContextualEmbedder
    let search: HybridSearch
    let vocabulary: SkillVocabulary

    public init(
        embedder: ContextualEmbedder,
        search: HybridSearch = HybridSearch(),
        vocabulary: SkillVocabulary = SkillVocabulary()
    ) {
        self.embedder = embedder
        self.search = search
        self.vocabulary = vocabulary
    }

    public struct Outcome: Sendable {
        public let results: [SkillResult]
        public let downgrades: Int
        public let elapsedMS: Int
    }

    public func judge(
        skills: [String],
        against candidates: [HybridSearch.Candidate]
    ) async throws -> Outcome {
        let chunkTexts = Dictionary(
            candidates.map { ($0.chunkID, $0.text) }, uniquingKeysWith: { first, _ in first }
        )
        let validator = EvidenceValidator(chunkTexts: chunkTexts, vocabulary: vocabulary)

        let start = ContinuousClock.now
        var results: [SkillResult] = []
        for skill in skills {
            let hits = search.search(
                query: skill,
                queryEmbedding: try embedder.embed(skill),
                in: candidates,
                limit: Self.evidencePerSkill
            )
            let claimed = try await judgeOne(skill: skill, hits: hits)
            results.append(validator.validate(claimed))
        }
        let elapsed = start.duration(to: .now)

        return Outcome(
            results: results,
            downgrades: results.filter { $0.downgradeReason != nil }.count,
            elapsedMS: Int(elapsed.components.seconds * 1000
                + elapsed.components.attoseconds / 1_000_000_000_000_000)
        )
    }

    private func judgeOne(skill: String, hits: [EvidenceHit]) async throws -> SkillResult {
        // Nothing retrieved means nothing to judge. Asking the model anyway would invite it to
        // answer from its own knowledge of the world rather than from this person's documents.
        guard !hits.isEmpty else {
            return SkillResult(
                skill: skill, classification: .notEvidenced, evidenceIds: [],
                rationale: "No passage in your documents came back for this requirement.",
                downgradeReason: "search returned nothing, so nothing could be assessed"
            )
        }

        let session = LanguageModelSession(instructions: Prompts.skillJudgement)
        let prompt = Prompts.skillJudgementPayload(
            skill: skill, evidence: hits.map { (id: $0.chunkID, text: $0.text) }
        )
        try await JobExtractor.assertFits(
            "skill judgement", Prompts.skillJudgement, prompt, SkillJudgementDraft.generationSchema
        )

        let draft = try await session.respond(
            to: prompt,
            generating: SkillJudgementDraft.self,
            options: GenerationOptions(temperature: 0.0)
        ).content

        return SkillResult(
            skill: skill,
            classification: SkillClassification(rawValue: draft.classification.rawValue) ?? .notEvidenced,
            evidenceIds: draft.evidenceIds,
            rationale: draft.rationale
        )
    }
}
