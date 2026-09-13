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

    /// Judges one requirement. Exposed so a caller can decide what a single failure means
    /// rather than losing a whole run to it.
    public func judge(
        skill: String,
        named: [String] = [],
        against candidates: [HybridSearch.Candidate]
    ) async throws -> SkillResult {
        let chunkTexts = Dictionary(
            candidates.map { ($0.chunkID, $0.text) }, uniquingKeysWith: { first, _ in first }
        )
        let hits = search.search(
            query: skill,
            queryEmbedding: try embedder.embed(skill),
            in: candidates,
            limit: Self.evidencePerSkill
        )
        if !RequirementPoint.isCheckable(skill, named: named, vocabulary: vocabulary) {
            return Self.yourCall(skill, hits: hits)
        }
        let claimed = try await judgeOne(skill: skill, hits: hits)
        var validated = EvidenceValidator(chunkTexts: chunkTexts, vocabulary: vocabulary)
            .validate(claimed)
        validated.droppedEvidence = claimed.droppedEvidence
        return validated
    }

    /// How many passages to put in front of the user for a requirement code cannot check.
    static let passagesForYourCall = 2

    /// No model call, deliberately. Set B measured the model claiming evidence for 48 of 48
    /// skills the documents did not contain, so its yes on an uncheckable requirement would be
    /// shown with no check behind it. The passages retrieval found are real, and are what the
    /// user needs to judge it.
    static func yourCall(_ skill: String, hits: [EvidenceHit]) -> SkillResult {
        SkillResult(
            skill: skill,
            classification: .yourCall,
            evidenceIds: hits.prefix(passagesForYourCall).map(\.chunkID),
            rationale: hits.isEmpty
                ? "Nothing in this requirement can be matched in code, and no passage came back for it. Yours to judge."
                : "Nothing in this requirement can be matched in code, so no verdict is given. These are the closest passages in your documents; yours to judge.")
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
            if !RequirementPoint.isCheckable(skill, vocabulary: vocabulary) {
                results.append(Self.yourCall(skill, hits: hits))
                continue
            }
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

        // Trim from the bottom of the ranking until the prompt fits, driven by the model's own
        // refusal rather than by an estimate.
        //
        // ContextBudget's estimate is not accurate enough to gate this. It sums instructions,
        // prompt and schema separately while a real session holds more than their total, so it
        // passed a prompt that then failed at 4089 tokens of a 4096 window. The refusal is
        // exact, so it is what drives the loop.
        //
        // The need arises where the documents do not contain the requirement at all: with no
        // keyword to anchor on, ranking falls back to weak similarity and can return the longest
        // chunks in the corpus. "Rails", five characters, is what blew the window.
        //
        // Dropping the lowest-ranked passages is the safe way to lose, since they are the least
        // likely to be the proof. The count travels on the result so a claim weakened by a
        // dropped passage is not read as an absence.
        var kept = hits
        while true {
            let prompt = Prompts.skillJudgementPayload(
                skill: skill, evidence: kept.map { (id: $0.chunkID, text: $0.text) }
            )
            do {
                let session = LanguageModelSession(instructions: Prompts.skillJudgement)
                let draft = try await session.respond(
                    to: prompt,
                    generating: SkillJudgementDraft.self,
                    options: GenerationOptions(temperature: 0.0)
                ).content
                return SkillResult(
                    skill: skill,
                    classification: SkillClassification(rawValue: draft.classification.rawValue)
                        ?? .notEvidenced,
                    evidenceIds: draft.evidenceIds,
                    rationale: draft.rationale,
                    droppedEvidence: hits.count - kept.count
                )
            } catch let error as LanguageModelSession.GenerationError {
                guard case .exceededContextWindowSize = error, kept.count > 1 else { throw error }
                kept.removeLast()
            }
        }
    }
}
