import Testing
@testable import JobellKit

/// Written before the prompt, as brief 10 requires.
///
/// This validator is the safety net that stops phase 4 inventing qualifications, so it is
/// specified by tests first and the prompt is written to satisfy it afterwards, not the other
/// way round. Every downgrade rule in brief 6 has a test, and so does the direction of the
/// downgrade: the validator may only ever weaken a claim.
@Suite("Evidence validator")
struct EvidenceValidatorTests {
    let chunks: [String: String] = [
        "resume#1": "AGARSCOPE - Automated Bacterial Colony Counting. Built a U2-Net segmentation "
            + "stage for Petri dish detection, then benchmarked YOLOv8n and YOLOv11s.",
        "resume#2": "VIREEL - AI-Powered Video Clipping App. MLX Whisper speech-to-text feeding a "
            + "4-bit quantized Llama-3.2-3B-Instruct summarizer.",
        "resume#3": "Bachelor of Computer Science, Universitas Negeri Surabaya, GPA 3.86/4.00.",
        "resume#4": "Built an end-to-end pipeline and trained the model on a large dataset.",
    ]

    func validate(_ result: SkillResult) -> SkillResult {
        EvidenceValidator(chunkTexts: chunks).validate([result])[0]
    }

    // MARK: - Rule 1: a claim with no evidence at all

    @Test("strong with no evidence ids becomes unknown")
    func strongWithoutEvidence() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .evidenced,
            evidenceIds: [], rationale: "obviously experienced"
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
        #expect(out.downgradeReason != nil)
    }

    @Test("partial with no evidence ids becomes unknown")
    func partialWithoutEvidence() {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: .evidenced, evidenceIds: [], rationale: ""
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
    }

    // MARK: - Rule 2: a claim citing a chunk that does not exist

    /// The most dangerous failure: an id that looks plausible and points at nothing. Without
    /// this check a fabricated citation reads exactly like a real one.
    @Test("an evidence id that matches no chunk becomes unknown")
    func inventedChunkID() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .evidenced,
            evidenceIds: ["resume#99"], rationale: "cited a chunk that does not exist"
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
        #expect(out.evidenceIds.isEmpty)
    }

    @Test("one real id does not rescue one invented id")
    func mixedRealAndInvented() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .evidenced,
            evidenceIds: ["resume#1", "resume#99"], rationale: ""
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
    }

    // MARK: - Rule 3: a claim whose cited chunk does not contain the skill

    @Test("a real chunk that does not mention the skill becomes unknown")
    func chunkDoesNotContainSkill() {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: .evidenced,
            evidenceIds: ["resume#1"], rationale: "cited a real chunk about something else"
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
    }

    /// Generic words that travel with a skill must not be enough. If "model" and "training"
    /// counted, the validator would pass nearly every chunk and protect nothing.
    @Test("generic co-occurring words are not evidence")
    func genericWordsAreNotEvidence() {
        let out = validate(SkillResult(
            skill: "Machine Learning", classification: .evidenced,
            evidenceIds: ["resume#4"], rationale: "chunk says model and dataset"
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.wasDowngraded)
    }

    // MARK: - What must survive

    @Test("a claim naming the skill outright survives")
    func literalMatchSurvives() {
        let out = validate(SkillResult(
            skill: "Computer Science", classification: .evidenced,
            evidenceIds: ["resume#3"], rationale: "degree stated"
        ))
        #expect(out.classification == .evidenced)
        #expect(out.downgradeReason == nil)
    }

    /// A chunk naming YOLOv8 does demonstrate computer vision. Requiring the literal phrase
    /// would downgrade almost every true claim, which is a different way of being useless.
    @Test("a more specific technology counts as evidence of the concept")
    func narrowerTermCountsAsEvidence() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .evidenced,
            evidenceIds: ["resume#1"], rationale: "U2-Net and YOLOv8"
        ))
        #expect(out.classification == .evidenced)
    }

    @Test("a spelling variant counts as evidence")
    func aliasCountsAsEvidence() {
        let out = validate(SkillResult(
            skill: "LLM", classification: .evidenced,
            evidenceIds: ["resume#2"], rationale: "Llama-3.2 quantized"
        ))
        #expect(out.classification == .evidenced)
    }

    // MARK: - Direction

    /// notEvidenced asserts nothing about the user, so it needs no evidence, and the validator
    /// must never turn it into a claim.
    @Test("notEvidenced passes through untouched")
    func negativeClassificationUntouched() {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: .notEvidenced,
            evidenceIds: [], rationale: "not found in documents"
        ))
        #expect(out.classification == .notEvidenced)
        #expect(out.downgradeReason == nil)
    }

    /// The distinction the two classes cannot carry on their own: a genuine absence and a claim
    /// that failed its check both land on notEvidenced, and only the second is marked. Telling
    /// someone their documents lack a skill, when really a citation could not be verified, is a
    /// different and worse statement.
    @Test("a genuine absence is not marked as a failed check")
    func absenceIsNotAFailedCheck() {
        let absent = validate(SkillResult(
            skill: "Kubernetes", classification: .notEvidenced, evidenceIds: [], rationale: ""
        ))
        #expect(!absent.wasDowngraded)

        let failed = validate(SkillResult(
            skill: "Kubernetes", classification: .evidenced,
            evidenceIds: ["resume#99"], rationale: ""
        ))
        #expect(failed.classification == .notEvidenced)
        #expect(failed.wasDowngraded)
    }

    /// The validator is a one-way ratchet. It may weaken a claim and may never strengthen one,
    /// whatever the input, or it would become a second source of invention.
    @Test("the validator never strengthens a claim")
    func neverStrengthens() {
        // yourCall makes no claim, like notEvidenced, so it ranks with it. The matcher assigns it
        // before any model call and the validator must never produce it from a claim.
        let order: [SkillClassification: Int] = [.notEvidenced: 0, .yourCall: 0, .evidenced: 1]
        for classification in SkillClassification.allCases {
            for ids in [[], ["resume#1"], ["resume#99"], ["resume#1", "resume#4"]] {
                let out = validate(SkillResult(
                    skill: "Computer Vision", classification: classification,
                    evidenceIds: ids, rationale: ""
                ))
                #expect(order[out.classification]! <= order[classification]!)
                if classification == .evidenced { #expect(out.classification != .yourCall) }
            }
        }
    }

    @Test("surviving evidence keeps only the ids that actually support the claim")
    func evidenceIsPruned() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .evidenced,
            evidenceIds: ["resume#1", "resume#3"], rationale: ""
        ))
        #expect(out.classification == .evidenced)
        #expect(out.evidenceIds == ["resume#1"])
    }
}

@Suite("Fit tier")
struct FitTierTests {
    let passes = EligibilityDecision(
        outcome: .pass, eligibility: .openWorldwide, regionCoverage: nil,
        reason: "Posting accepts candidates from anywhere.", signals: []
    )
    let blocked = EligibilityDecision(
        outcome: .filteredOut, eligibility: .needsWorkAuthorization, regionCoverage: nil,
        reason: "Requires the right to work in a country where you do not hold one.",
        signals: ["Candidates must be authorized to work in the United States."]
    )
    let unsettled = EligibilityDecision(
        outcome: .needsReview, eligibility: .unclear, regionCoverage: nil,
        reason: "The posting does not state its work-authorization requirements.", signals: []
    )

    func result(_ skill: String, _ classification: SkillClassification) -> SkillResult {
        SkillResult(skill: skill, classification: classification,
                    evidenceIds: classification == .evidenced ? ["c1"] : [], rationale: "")
    }

    /// A requirement that was claimed and failed its check: notEvidenced, but marked.
    func unverified(_ skill: String) -> SkillResult {
        SkillResult(skill: skill, classification: .notEvidenced, evidenceIds: [],
                    rationale: "", downgradeReason: "evidenced -> notEvidenced: cited chunks that do not exist")
    }

    @Test("every requirement demonstrated is a strong fit")
    func strongFit() {
        let out = FitTierCalculator.assess(
            eligibility: passes,
            requiredResults: [result("Python", .evidenced), result("SQL", .evidenced)]
        )
        #expect(out.tier == .strongFit)
    }

    @Test("up to two gaps is a stretch, more is not ready")
    func gapThresholds() {
        let two = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .evidenced), result("Go", .notEvidenced), result("Rust", .notEvidenced),
        ])
        #expect(two.tier == .stretchFit)

        let three = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .evidenced), result("Go", .notEvidenced),
            result("Rust", .notEvidenced), result("C#", .notEvidenced),
        ])
        #expect(three.tier == .notReady)
    }

    /// Decided by the user, 2026-09-13, replacing brief 6's gate: eligibility informs and never
    /// blocks. Measured on set A, the eligibility reading was right for 13 of 40 postings, and
    /// four Indeed postings were read as needing work authorisation on the strength of "You must
    /// create an Indeed account". A gate trusting that reading would have hidden good jobs on a
    /// misread, and whether to pursue a job is the user's call, not the model's.
    @Test("a work authorisation reading does not stop the skills being assessed")
    func eligibilityInformsAndDoesNotBlock() {
        let out = FitTierCalculator.assess(
            eligibility: blocked,
            requiredResults: [result("Python", .evidenced), result("SQL", .evidenced)]
        )
        #expect(out.tier == .strongFit)
        // The reading and its quote still reach the user, so they can judge it themselves.
        #expect(out.eligibility.signals.count == 1)
        #expect(out.reason.contains(blocked.reason))
    }

    @Test("an unsettled eligibility reading does not replace the skill tier either")
    func unclearDoesNotReplaceTheTier() {
        let out = FitTierCalculator.assess(
            eligibility: unsettled, requiredResults: [result("Python", .evidenced)]
        )
        #expect(out.tier == .strongFit)
        #expect(out.reason.contains(unsettled.reason))
    }

    /// A failed check counts against the tier, and the reason has to say it was a failed check
    /// rather than an absence, because only one of those is about the user.
    @Test("an unverifiable claim counts against the tier but reads differently from a gap")
    func unverifiedIsNotAGap() {
        let out = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .evidenced), unverified("Kubernetes"),
        ])
        #expect(out.tier == .stretchFit)
        #expect(out.reason.contains("Claimed but not verifiable"))
        #expect(out.reason.contains("limit of the search"))
        #expect(out.gaps.isEmpty)
        #expect(out.unverified.count == 1)
    }

    @Test("the reason is never a percentage")
    func noPercentages() {
        let out = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .evidenced), result("Go", .notEvidenced),
        ])
        #expect(!out.reason.contains("%"))
    }
}

@Suite("Vocabulary lookup inside a requirement")
struct VocabularyPhraseTests {
    let vocabulary = SkillVocabulary()

    /// Postings write "Experience with PyTorch", not "PyTorch". An exact-key lookup finds
    /// nothing there, and the validator then hunts for the whole sentence inside a chunk and
    /// downgrades a sound claim for a reason unrelated to its evidence.
    @Test("a skill named inside a longer requirement still resolves", arguments: [
        ("Experience with PyTorch and TensorFlow", "Trained the model in PyTorch."),
        ("Led a team of engineers", "Led a small team through the migration."),
        ("Strong background in computer vision", "Benchmarked YOLOv8n for colony counting."),
        ("Working knowledge of RAG architectures", "Vector search over ChromaDB."),
    ])
    func resolvesInsidePhrase(_ requirement: String, _ chunk: String) {
        let supported = vocabulary.chunkSupports(skill: requirement, chunkText: chunk)
        #expect(supported, "\(requirement) should be supported by: \(chunk)")
    }

    @Test("an unrelated chunk still fails the check")
    func unrelatedStillFails() {
        let supported = vocabulary.chunkSupports(
            skill: "Experience with Kubernetes",
            chunkText: "Benchmarked YOLOv8n for colony counting."
        )
        #expect(!supported)
    }
}

@Suite("Vocabulary stemming")
struct VocabularyStemmingTests {
    let vocabulary = SkillVocabulary()

    /// A resume writes "managing team workloads" where the vocabulary says "managed a team".
    /// Without stemming the validator downgrades a sound claim over a verb tense, and the only
    /// alternative is listing every inflection of every term by hand.
    @Test("inflected forms still match", arguments: [
        ("Led a team of engineers", "Managing team workloads against the project timeline."),
        ("Research experience", "Published a paper at an international conference."),
        ("Computer Vision", "Ran object detection over the footage."),
    ])
    func inflectionsMatch(_ requirement: String, _ chunk: String) {
        let supported = vocabulary.chunkSupports(skill: requirement, chunkText: chunk)
        #expect(supported, "\(requirement) should be supported by: \(chunk)")
    }

    /// Stemming must not blur unrelated words into each other, or the validator starts
    /// accepting chunks that prove nothing.
    @Test("stemming does not collapse unrelated words")
    func noFalseCollapse() {
        let supported = vocabulary.chunkSupports(
            skill: "Experience with Kubernetes",
            chunkText: "Managing team workloads against the project timeline."
        )
        #expect(!supported)
        #expect(SkillVocabulary.stem("led") == "led")
        #expect(SkillVocabulary.stem("less") == "less")
    }
}
