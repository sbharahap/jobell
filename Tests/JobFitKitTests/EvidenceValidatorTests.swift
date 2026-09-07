import Testing
@testable import JobFitKit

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
            skill: "Computer Vision", classification: .strong,
            evidenceIds: [], rationale: "obviously experienced"
        ))
        #expect(out.classification == .unknown)
        #expect(out.downgradeReason != nil)
    }

    @Test("partial with no evidence ids becomes unknown")
    func partialWithoutEvidence() {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: .partial, evidenceIds: [], rationale: ""
        ))
        #expect(out.classification == .unknown)
    }

    // MARK: - Rule 2: a claim citing a chunk that does not exist

    /// The most dangerous failure: an id that looks plausible and points at nothing. Without
    /// this check a fabricated citation reads exactly like a real one.
    @Test("an evidence id that matches no chunk becomes unknown")
    func inventedChunkID() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .strong,
            evidenceIds: ["resume#99"], rationale: "cited a chunk that does not exist"
        ))
        #expect(out.classification == .unknown)
        #expect(out.evidenceIds.isEmpty)
    }

    @Test("one real id does not rescue one invented id")
    func mixedRealAndInvented() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .strong,
            evidenceIds: ["resume#1", "resume#99"], rationale: ""
        ))
        #expect(out.classification == .unknown)
    }

    // MARK: - Rule 3: a claim whose cited chunk does not contain the skill

    @Test("a real chunk that does not mention the skill becomes unknown")
    func chunkDoesNotContainSkill() {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: .strong,
            evidenceIds: ["resume#1"], rationale: "cited a real chunk about something else"
        ))
        #expect(out.classification == .unknown)
    }

    /// Generic words that travel with a skill must not be enough. If "model" and "training"
    /// counted, the validator would pass nearly every chunk and protect nothing.
    @Test("generic co-occurring words are not evidence")
    func genericWordsAreNotEvidence() {
        let out = validate(SkillResult(
            skill: "Machine Learning", classification: .strong,
            evidenceIds: ["resume#4"], rationale: "chunk says model and dataset"
        ))
        #expect(out.classification == .unknown)
    }

    // MARK: - What must survive

    @Test("a claim naming the skill outright survives")
    func literalMatchSurvives() {
        let out = validate(SkillResult(
            skill: "Computer Science", classification: .strong,
            evidenceIds: ["resume#3"], rationale: "degree stated"
        ))
        #expect(out.classification == .strong)
        #expect(out.downgradeReason == nil)
    }

    /// A chunk naming YOLOv8 does demonstrate computer vision. Requiring the literal phrase
    /// would downgrade almost every true claim, which is a different way of being useless.
    @Test("a more specific technology counts as evidence of the concept")
    func narrowerTermCountsAsEvidence() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .strong,
            evidenceIds: ["resume#1"], rationale: "U2-Net and YOLOv8"
        ))
        #expect(out.classification == .strong)
    }

    @Test("a spelling variant counts as evidence")
    func aliasCountsAsEvidence() {
        let out = validate(SkillResult(
            skill: "LLM", classification: .partial,
            evidenceIds: ["resume#2"], rationale: "Llama-3.2 quantized"
        ))
        #expect(out.classification == .partial)
    }

    // MARK: - Direction

    /// gap and unknown assert nothing about the user, so they need no evidence and must never
    /// be strengthened by the validator.
    @Test("gap and unknown pass through untouched", arguments: [SkillClassification.gap, .unknown])
    func negativeClassificationsUntouched(_ classification: SkillClassification) {
        let out = validate(SkillResult(
            skill: "Kubernetes", classification: classification,
            evidenceIds: [], rationale: "not found in documents"
        ))
        #expect(out.classification == classification)
        #expect(out.downgradeReason == nil)
    }

    /// The validator is a one-way ratchet. It may weaken a claim and may never strengthen one,
    /// whatever the input, or it would become a second source of invention.
    @Test("the validator never strengthens a claim")
    func neverStrengthens() {
        let order: [SkillClassification: Int] = [.gap: 0, .unknown: 1, .partial: 2, .strong: 3]
        for classification in SkillClassification.allCases {
            for ids in [[], ["resume#1"], ["resume#99"], ["resume#1", "resume#4"]] {
                let out = validate(SkillResult(
                    skill: "Computer Vision", classification: classification,
                    evidenceIds: ids, rationale: ""
                ))
                #expect(order[out.classification]! <= order[classification]!)
            }
        }
    }

    @Test("surviving evidence keeps only the ids that actually support the claim")
    func evidenceIsPruned() {
        let out = validate(SkillResult(
            skill: "Computer Vision", classification: .strong,
            evidenceIds: ["resume#1", "resume#3"], rationale: ""
        ))
        #expect(out.classification == .strong)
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
                    evidenceIds: classification == .strong || classification == .partial ? ["c1"] : [],
                    rationale: "")
    }

    @Test("every requirement demonstrated is a strong fit")
    func strongFit() {
        let out = FitTierCalculator.assess(
            eligibility: passes,
            requiredResults: [result("Python", .strong), result("SQL", .partial)]
        )
        #expect(out.tier == .strongFit)
    }

    @Test("up to two gaps is a stretch, more is not ready")
    func gapThresholds() {
        let two = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .strong), result("Go", .gap), result("Rust", .gap),
        ])
        #expect(two.tier == .stretchFit)

        let three = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .strong), result("Go", .gap), result("Rust", .gap), result("C#", .gap),
        ])
        #expect(three.tier == .notReady)
    }

    /// Brief 6: eligibility is a gate, so a posting the user cannot take is filtered out
    /// without its skills being counted, however well they match.
    @Test("work authorisation blocks a posting whose skills all match")
    func eligibilityOutranksAPerfectMatch() {
        let out = FitTierCalculator.assess(
            eligibility: blocked,
            requiredResults: [result("Python", .strong), result("SQL", .strong)]
        )
        #expect(out.tier == .filteredOut)
        // The quote has to reach the user, or they cannot judge the call or override it.
        #expect(out.eligibility.signals.count == 1)
    }

    @Test("unsettled eligibility goes to review, never silently dropped")
    func unclearGoesToReview() {
        let out = FitTierCalculator.assess(
            eligibility: unsettled, requiredResults: [result("Python", .strong)]
        )
        #expect(out.tier == .needsReview)
    }

    /// unknown means the search could not verify, not that the user lacks the skill. It counts
    /// against the tier, and the reason has to say which of the two it is.
    @Test("unverified skills count against the tier but read differently from gaps")
    func unknownIsNotAGap() {
        let out = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .strong), result("Kubernetes", .unknown),
        ])
        #expect(out.tier == .stretchFit)
        #expect(out.reason.contains("Could not be verified"))
        #expect(out.reason.contains("limit of the search"))
        #expect(out.gaps.isEmpty)
    }

    @Test("the reason is never a percentage")
    func noPercentages() {
        let out = FitTierCalculator.assess(eligibility: passes, requiredResults: [
            result("Python", .strong), result("Go", .gap),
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
