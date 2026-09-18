import Foundation
import FoundationModels

/// Produces per-line resume suggestions for one posting (brief 16).
///
/// One model call per line, and every result passed through `TailoringValidator` before it can
/// be shown. Set B measured why that order matters: asked about 48 requirements the documents do
/// not contain, the model claimed evidence for all 48. The prompt is not the safeguard here.
public struct ResumeTailor: Sendable {
    /// Passages offered per line. Fewer than skill matching uses: a rewrite needs the line's own
    /// supporting facts, not a survey of the whole corpus, and a smaller prompt leaves room for
    /// the rewrite itself.
    public static let evidencePerLine = 5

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
        public let session: TailoringSession
        /// Suggestions the validator threw out. Reported rather than hidden, because the rate
        /// of these is the hallucination measurement (brief 7.2).
        public let rejected: Int
        public let elapsedMS: Int
    }

    /// `lines` are the resume lines worth tailoring; `requirements` are what the posting asks
    /// for. A line is rewritten against the requirement it most nearly already addresses.
    public func suggest(
        lines: [ResumeLine],
        requirements: [String],
        against candidates: [HybridSearch.Candidate]
    ) async throws -> Outcome {
        let evidenceChunks = Dictionary(
            candidates.map { ($0.chunkID, $0.text) }, uniquingKeysWith: { first, _ in first }
        )
        let validator = TailoringValidator(
            evidenceChunks: evidenceChunks, vocabulary: vocabulary,
            otherLines: lines.map(\.text))
        let requirementText = requirements.joined(separator: "; ")

        let start = ContinuousClock.now
        var suggestions: [Suggestion] = []
        for line in lines {
            let hits = search.search(
                query: line.text,
                queryEmbedding: try embedder.embed(line.text),
                in: candidates,
                limit: Self.evidencePerLine
            )
            guard !hits.isEmpty else { continue }

            let draft = try await propose(line: line.text, requirement: requirementText, hits: hits)
            // A rewrite identical to the original is not a suggestion, and showing it would make
            // the user review a decision that has no consequence.
            let proposed = draft.proposedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard proposed != line.text.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }

            suggestions.append(validator.validate(Suggestion(
                id: "sug-\(suggestions.count)",
                anchorRange: line.anchorRange,
                originalText: line.text,
                proposedText: proposed,
                reason: draft.reason,
                evidenceIds: draft.evidenceIds
            )))
        }
        let elapsed = start.duration(to: .now)

        suggestions = Self.rejectRepeats(suggestions)

        // A rejected suggestion is not offered at all. Showing a blocked rewrite invites the
        // user to accept it, which is exactly what the validator exists to prevent.
        let offered = suggestions.filter { $0.rejectionReason == nil }
        return Outcome(
            session: TailoringSession(suggestions: offered),
            rejected: suggestions.count - offered.count,
            elapsedMS: Int(elapsed.components.seconds * 1000
                + elapsed.components.attoseconds / 1_000_000_000_000_000)
        )
    }

    /// Rejects a suggestion whose rewrite repeats an earlier one's, word for word.
    ///
    /// Measured in the app: two different resume lines both came back as "Developed a machine
    /// learning model with multiple hyperparameter variations to achieve optimal accuracy in
    /// classifying student stress levels." The validator compares a rewrite with the resume's
    /// other lines, not with other rewrites, so both passed; accepting both would print the
    /// sentence twice. The first is kept, since it is the one the user reads first.
    static func rejectRepeats(_ suggestions: [Suggestion]) -> [Suggestion] {
        var seen = Set<String>()
        return suggestions.map { suggestion in
            guard suggestion.rejectionReason == nil else { return suggestion }
            let key = suggestion.proposedText.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
            guard seen.insert(key).inserted else {
                return Suggestion(
                    id: suggestion.id, anchorRange: suggestion.anchorRange,
                    originalText: suggestion.originalText, proposedText: suggestion.proposedText,
                    finalText: suggestion.originalText, reason: suggestion.reason,
                    evidenceIds: suggestion.evidenceIds, status: .rejected,
                    rejectionReason: "the rewrite repeats another suggestion")
            }
            return suggestion
        }
    }

    /// Exposed so the eval harness can see what the validator threw out, which is the
    /// hallucination measurement. The app only ever sees what survived.
    public func suggestIncludingRejected(
        lines: [ResumeLine],
        requirements: [String],
        against candidates: [HybridSearch.Candidate]
    ) async throws -> [Suggestion] {
        let evidenceChunks = Dictionary(
            candidates.map { ($0.chunkID, $0.text) }, uniquingKeysWith: { first, _ in first }
        )
        let validator = TailoringValidator(
            evidenceChunks: evidenceChunks, vocabulary: vocabulary,
            otherLines: lines.map(\.text))
        let requirementText = requirements.joined(separator: "; ")

        var out: [Suggestion] = []
        for line in lines {
            let hits = search.search(
                query: line.text, queryEmbedding: try embedder.embed(line.text),
                in: candidates, limit: Self.evidencePerLine
            )
            guard !hits.isEmpty else { continue }
            let draft = try await propose(line: line.text, requirement: requirementText, hits: hits)
            out.append(validator.validate(Suggestion(
                id: "sug-\(out.count)",
                anchorRange: line.anchorRange,
                originalText: line.text,
                proposedText: draft.proposedText.trimmingCharacters(in: .whitespacesAndNewlines),
                reason: draft.reason,
                evidenceIds: draft.evidenceIds
            )))
        }
        // The harness measures what the app offers, so it sees repeats rejected the same way.
        return Self.rejectRepeats(out)
    }

    private func propose(
        line: String, requirement: String, hits: [EvidenceHit]
    ) async throws -> ResumeLineDraft {
        var kept = hits
        while true {
            let prompt = Prompts.resumeLinePayload(
                line: line, requirement: requirement,
                evidence: kept.map { (id: $0.chunkID, text: $0.text) }
            )
            do {
                let session = LanguageModelSession(instructions: Prompts.resumeLine)
                return try await session.respond(
                    to: prompt,
                    generating: ResumeLineDraft.self,
                    // Drafting is the one generative step in the pipeline, so it is not pinned
                    // to zero the way extraction is (brief 2.1, dynamic profiles).
                    options: GenerationOptions(temperature: 0.3)
                ).content
            } catch let error as LanguageModelSession.GenerationError {
                guard case .exceededContextWindowSize = error, kept.count > 1 else { throw error }
                kept.removeLast()
            }
        }
    }
}

/// A line of the resume, with where it sits so a margin annotation can line up with it.
public struct ResumeLine: Sendable, Equatable {
    public let text: String
    public let anchorRange: AnchorRange

    public init(text: String, anchorRange: AnchorRange) {
        self.text = text
        self.anchorRange = anchorRange
    }
}
