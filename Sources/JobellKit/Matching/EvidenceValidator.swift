import Foundation

/// Enforces brief 6 in code: a skill claim survives only if its evidence holds up.
///
/// This is the safety net phase 4 rests on. Resume tailoring may only write what the knowledge
/// base supports, and this is what decides what the knowledge base supports. Brief 0.1 is
/// explicit that the rule is enforced by a validator rather than by asking the model nicely,
/// because a prompt is a request and this is a guarantee.
///
/// It is a one-way ratchet: it can weaken a claim to `unknown` and can never strengthen one.
public struct EvidenceValidator: Sendable {
    /// Chunk id to chunk text, for the chunks that actually exist.
    let chunkTexts: [String: String]
    let vocabulary: SkillVocabulary

    public init(chunkTexts: [String: String], vocabulary: SkillVocabulary = SkillVocabulary()) {
        self.chunkTexts = chunkTexts
        self.vocabulary = vocabulary
    }

    public func validate(_ results: [SkillResult]) -> [SkillResult] {
        results.map(validate)
    }

    /// The pseudocode in brief 6, in order.
    public func validate(_ result: SkillResult) -> SkillResult {
        // notEvidenced makes no claim about the user, so there is nothing to substantiate.
        guard result.classification == .evidenced else { return result }

        guard !result.evidenceIds.isEmpty else {
            return downgrade(result, "no evidence was cited")
        }

        let missing = result.evidenceIds.filter { chunkTexts[$0] == nil }
        guard missing.isEmpty else {
            // A citation pointing at nothing is the most dangerous failure here, because it
            // reads exactly like a real one until someone checks.
            return downgrade(result, "cited chunks that do not exist: \(missing.joined(separator: ", "))")
        }

        let supporting = result.evidenceIds.filter { id in
            guard let text = chunkTexts[id] else { return false }
            return vocabulary.chunkSupports(skill: result.skill, chunkText: text)
        }
        guard !supporting.isEmpty else {
            return downgrade(result, "no cited chunk mentions \(result.skill)")
        }

        // Keep only the citations that carry weight, so what the user is shown is what was
        // actually checked.
        return SkillResult(
            skill: result.skill,
            classification: result.classification,
            evidenceIds: supporting,
            rationale: result.rationale,
            downgradeReason: nil
        )
    }

    private func downgrade(_ result: SkillResult, _ reason: String) -> SkillResult {
        SkillResult(
            skill: result.skill,
            // Downgrades only ever move towards "not shown". The reason field carries why,
            // because the user must not read a failed check as a verdict about them.
            classification: .notEvidenced,
            evidenceIds: [],
            rationale: result.rationale,
            downgradeReason: "\(result.classification.rawValue) -> unknown: \(reason)"
        )
    }
}
