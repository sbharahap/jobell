import Foundation

/// Blocks a resume suggestion that claims anything the user's documents do not support.
///
/// Stricter than `EvidenceValidator`, and deliberately so. A wrong skill classification shows a
/// wrong label on a screen; a wrong resume line goes into a document sent to an employer and
/// defended in an interview. So an unsupported claim rejects the whole suggestion rather than
/// weakening it: brief 7.2 sets the hallucination rate at zero, and zero has no softer version.
///
/// What it checks, from brief 0.1: no skill, no number, no claim that is not already in the
/// evidence this suggestion cites. What it does not check is anything the user typed themselves
/// (brief 16.2), because that is their resume and their claim to make.
public struct TailoringValidator: Sendable {
    let evidenceChunks: [String: String]
    let vocabulary: SkillVocabulary
    /// Every other line of the resume, so a rewrite that turns one bullet into a copy of
    /// another can be caught.
    let otherLines: [String]

    public init(
        evidenceChunks: [String: String],
        vocabulary: SkillVocabulary = SkillVocabulary(),
        otherLines: [String] = []
    ) {
        self.evidenceChunks = evidenceChunks
        self.vocabulary = vocabulary
        self.otherLines = otherLines
    }

    public func validate(_ suggestions: [Suggestion]) -> [Suggestion] {
        suggestions.map(validate)
    }

    public func validate(_ suggestion: Suggestion) -> Suggestion {
        // The user's own words are never blocked. The UI marks them as unverified instead.
        guard suggestion.status != .editedManual else { return suggestion }

        guard !suggestion.evidenceIds.isEmpty else {
            return reject(suggestion, "the suggestion cites no evidence")
        }
        let missing = suggestion.evidenceIds.filter { evidenceChunks[$0] == nil }
        guard missing.isEmpty else {
            return reject(suggestion, "cites passages that do not exist: \(missing.joined(separator: ", "))")
        }

        let cited = suggestion.evidenceIds.compactMap { evidenceChunks[$0] }.joined(separator: "\n")
        // The original line is support for itself: keeping a fact the resume already states is
        // not a new claim.
        let supported = Self.normalize(cited + "\n" + suggestion.originalText)

        // `normalize` already pads both ends, so the token is used as it comes back. Padding it
        // again searches for doubled spaces and never matches anything.
        // A rewrite that reproduces another bullet is not a rewrite. Observed on the real
        // resume: "Built LLM pipelines with structured outputs" came back as a copy of the
        // next bullet, and the exported document carried the same sentence twice. Nothing is
        // invented, so the claim checks pass it; it is still wrong.
        let proposed = Self.normalize(suggestion.proposedText)
        let originals = Self.normalize(suggestion.originalText)
        if proposed != originals, otherLines.contains(where: { Self.normalize($0) == proposed }) {
            return reject(suggestion, "the rewrite duplicates another line of the resume")
        }

        let addedClaims = Self.claimTokens(in: suggestion.proposedText)
            .filter { !supported.contains(Self.normalize($0)) }

        guard addedClaims.isEmpty else {
            return reject(
                suggestion,
                "adds claims the cited evidence does not support: \(addedClaims.sorted().joined(separator: ", "))"
            )
        }

        return Suggestion(
            id: suggestion.id,
            anchorRange: suggestion.anchorRange,
            originalText: suggestion.originalText,
            proposedText: suggestion.proposedText,
            finalText: suggestion.finalText,
            reason: suggestion.reason,
            evidenceIds: suggestion.evidenceIds,
            status: suggestion.status,
            rejectionReason: nil,
            collectiveVoiceEvidence: Self.isCollectiveVoice(cited)
        )
    }

    private func reject(_ suggestion: Suggestion, _ reason: String) -> Suggestion {
        Suggestion(
            id: suggestion.id,
            anchorRange: suggestion.anchorRange,
            originalText: suggestion.originalText,
            proposedText: suggestion.proposedText,
            // Rejected means the resume keeps the line it already had. A blocked suggestion
            // must never be able to reach the exported document.
            finalText: suggestion.originalText,
            reason: suggestion.reason,
            evidenceIds: suggestion.evidenceIds,
            status: .rejected,
            rejectionReason: reason,
            collectiveVoiceEvidence: false
        )
    }

    // MARK: - What counts as a claim

    /// Tokens that assert something checkable: technology names and numbers.
    ///
    /// Ordinary rewording is not a claim. Turning "Built" into "Designed and shipped" adds words
    /// and asserts nothing new, and a validator that flagged it would block the feature it is
    /// meant to protect. What it looks for instead is the two things brief 0.1 names: skills and
    /// figures.
    static func claimTokens(in text: String) -> [String] {
        var tokens: [String] = []
        let words = text.split(whereSeparator: { $0 == " " || $0.isNewline }).map(String.init)

        for (index, raw) in words.enumerated() {
            let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:()[]\"'"))
            guard !word.isEmpty else { continue }

            // Any figure: a percentage, a count, a version, a duration.
            if word.contains(where: \.isNumber) {
                tokens.append(word)
                continue
            }
            // A technology name: capitalised past the first word, or carrying punctuation
            // English words do not use.
            let isFirstWord = index == 0
            if !isFirstWord, let first = word.first, first.isUppercase {
                tokens.append(word)
                continue
            }
            if word.contains("+") || word.contains("#") {
                tokens.append(word)
            }
        }
        return tokens
    }

    /// "we", "our team", "kami": the sentence says a group did it and not who.
    static func isCollectiveVoice(_ text: String) -> Bool {
        let haystack = normalize(text)
        return ["we", "our", "kami", "tim kami"]
            .contains { haystack.contains(" " + $0 + " ") }
    }

    static func normalize(_ text: String) -> String {
        " " + text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: ".-%+#")))
            .filter { !$0.isEmpty }
            .joined(separator: " ") + " "
    }
}
