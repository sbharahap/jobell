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

        let supportedKeys = " " + SkillVocabulary.normalizeKey(cited + "\n" + suggestion.originalText) + " "
        let addedClaims = Self.claimTokens(in: suggestion.proposedText)
            .filter { !supported.contains(Self.normalize($0)) }
            + vocabulary.termsMentioned(in: suggestion.proposedText)
            .filter { !supportedKeys.contains(" " + SkillVocabulary.normalizeKey($0) + " ") }

        guard addedClaims.isEmpty else {
            return reject(
                suggestion,
                "adds claims the cited evidence does not support: \(addedClaims.sorted().joined(separator: ", "))"
            )
        }

        // Folding another bullet into this one prints it twice. Seen: a certificate line rewritten
        // to also name two other certificates, each already on its own line.
        let proposedWords = Self.meaningfulWords(suggestion.proposedText)
        let originalWords = Self.meaningfulWords(suggestion.originalText)
        for other in otherLines where Self.normalize(other) != originals {
            let theirs = Self.meaningfulWords(other).subtracting(originalWords)
            guard theirs.count >= Self.shortestComparableLine else { continue }
            let absorbed = Double(theirs.intersection(proposedWords).count) / Double(theirs.count)
            if absorbed >= Self.absorbedLineShare {
                return reject(suggestion, "the rewrite folds in another line of the resume: \(other.prefix(60))")
            }
        }

        // Checked before claims, because a rewrite about a different thing can be fully supported.
        let kept = Self.subjectRetention(original: suggestion.originalText, proposed: suggestion.proposedText)
        if let kept, kept < Self.minimumSubjectRetention {
            return reject(
                suggestion,
                "the rewrite describes something other than the original line: it keeps \(Int(kept * 100))% of that line's words"
            )
        }

        let addedStanding = Self.qualitativeClaims(in: suggestion.proposedText)
            .filter { !supportedKeys.contains(" " + SkillVocabulary.normalizeKey($0) + " ") }
        guard addedStanding.isEmpty else {
            return reject(
                suggestion,
                "claims standing, leadership or scale the cited evidence does not state: \(addedStanding.joined(separator: ", "))"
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
                continue
            }
            // A capital after the first letter marks a product name however it starts: iOS,
            // macOS, gRPC, NumPy. The first-letter rule above misses all of them.
            if word.dropFirst().contains(where: \.isUppercase) {
                tokens.append(word)
            }
        }
        return tokens
    }

    // MARK: - Staying on subject

    /// Share of the original line's meaningful words a rewrite must keep.
    ///
    /// Every fact in a swapped rewrite can be true and cited, so no claim check catches it: the
    /// user found a startup's PPE bullet replaced by the portfolio's student-stress project, under
    /// the wrong internship. Measured on the user's resume against a real posting, the rewrites
    /// that swapped in another project or certificate kept at most 21% of the original's words,
    /// and those that kept the subject kept at least 58%. The line is drawn in that gap.
    static let minimumSubjectRetention = 0.4
    /// Share of another line's own words (those not in the original) that marks it as folded in.
    static let absorbedLineShare = 0.6
    /// Below this many meaningful words the share is too coarse to mean anything.
    static let shortestComparableLine = 4

    static let fillerWords: Set<String> = [
        "a", "an", "the", "and", "or", "of", "in", "on", "for", "to", "with", "by", "from", "at", "as",
        "into", "over", "via", "using", "use", "used", "is", "are", "was", "were", "be", "been", "this",
        "that", "these", "those", "it", "its", "their", "our", "my", "we", "they", "also", "more", "most",
        "than", "then", "such", "including", "across", "within", "while", "about", "per", "each", "all",
        "any", "both", "other", "new", "based",
    ]

    static func meaningfulWords(_ text: String) -> Set<String> {
        Set(text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !fillerWords.contains($0) && !$0.allSatisfy(\.isNumber) }
            .map(SkillVocabulary.stem))
    }

    /// Nil when the original is too short to judge.
    ///
    /// Measured both ways, and the higher share counts. Counting only how much of the original a
    /// rewrite kept punished condensing: Set C blocked 59 rewrites, and every one of the 9 that
    /// were a long summary line tightened into a shorter one scored under 0.35 that way while
    /// 0.75 to 1.00 of their words came from the line. A swapped subject is low both ways - the
    /// student-stress rewrite kept 15% of its line and took 21% of its words from it.
    static func subjectRetention(original: String, proposed: String) -> Double? {
        let before = meaningfulWords(original)
        guard before.count >= shortestComparableLine else { return nil }
        let after = meaningfulWords(proposed)
        let shared = Double(before.intersection(after).count)
        let kept = shared / Double(before.count)
        let sourced = after.isEmpty ? 0 : shared / Double(after.count)
        return max(kept, sourced)
    }

    /// Words asserting standing, leadership or scale.
    ///
    /// `claimTokens` catches technologies and figures and deliberately ignores ordinary words,
    /// which let these through: probed, the validator passed "Led a team ... serving many
    /// customer teams" and "scalable, reliable full-stack solutions" on a line whose evidence
    /// said neither, and on real output it offered "Expert in Prompt Engineering". Each is an
    /// interview question the user would have to answer.
    ///
    /// A list, chosen by the user over rejecting every new word, which would also block
    /// "Developed" for "Built". Its weakness is that a claim worded outside it passes, so it is
    /// written to be extended rather than to be complete. Terms are matched stemmed and as whole
    /// words, and none is a fragment of a technical term: "deep" is absent because of "deep
    /// learning", "master" because of "Master's degree".
    static let standingClaims: [String] = [
        // Self-rating
        "expert", "expertise", "extensive", "extensively", "seasoned", "veteran", "proficient",
        "proficiency", "mastery", "accomplished", "proven", "track record", "world class",
        "highly skilled", "specialist", "specializing", "specialized", "senior", "advanced",
        // Leadership and ownership
        "led", "managed", "mentored", "supervised", "spearheaded", "headed", "oversaw",
        "championed", "drove", "team lead", "leadership", "cross functional", "stakeholders",
        // Scale and impact
        "scalable", "at scale", "large scale", "high traffic", "high availability",
        "mission critical", "enterprise", "production grade", "reliable", "robust",
        "efficient", "efficiently", "optimized", "high performance", "significantly",
        "dramatically", "millions", "thousands", "customer", "customers",
        // Found by Set C's independent check, outside the first list: a rewrite offered "LLM
        // pipelines for real-time and near-real-time data processing" to a resume that says
        // nothing about latency, borrowing the phrase from the posting.
        "real time", "low latency", "high throughput", "streamlined",
    ]

    static func qualitativeClaims(in text: String) -> [String] {
        let haystack = " " + SkillVocabulary.normalizeKey(text) + " "
        return standingClaims.filter { haystack.contains(" " + SkillVocabulary.normalizeKey($0) + " ") }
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
