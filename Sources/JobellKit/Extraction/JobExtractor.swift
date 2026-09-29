import Foundation
import FoundationModels

public enum ExtractionError: Error, LocalizedError {
    case modelUnavailable(String)
    case inputTooShort(Int)
    case generationFailed(stage: String, underlying: String)
    case guardrailRefused(stage: String, attempts: Int)
    case tooLongForContext(stage: String, used: Int, contextSize: Int)
    case unsupportedLanguage(detected: String, confidence: Double)
    /// The gate let the text through and the model refused it anyway.
    ///
    /// Kept apart from `unsupportedLanguage` because the two need opposite explanations. Sharing
    /// one message produced a real falsehood: a posting the detector read as English at 80%
    /// confidence, in a language the model does list, was reported as "the on-device model does
    /// not read English".
    ///
    /// `detectedIsListed` says whether the detected language is one the model lists. The first
    /// version of this message asserted that it was, unconditionally, and so told the user
    /// "Indonesian ... which the model does list" about a language the model does not read.
    case modelRefusedLanguage(stage: String, detected: String, confidence: Double, detectedIsListed: Bool)

    public var errorDescription: String? {
        switch self {
        case .modelUnavailable(let explanation):
            // Already a sentence written for the user by ModelReadiness.
            return explanation
        case .inputTooShort(let count):
            return "Only \(count) characters of posting text were found. That is too little to analyse. Try a fuller screenshot or paste the posting text."
        case .generationFailed(let stage, let underlying):
            // Brief 10: report model failures honestly rather than returning an empty result.
            return "The model failed during \(stage): \(underlying)"
        case .unsupportedLanguage(let detected, let confidence):
            // `confidence` is the share of the judged text in unreadable languages, measured line by line.
            return "About \(Int(confidence * 100))% of this posting is written in \(detected), and the on-device model does not read that language. It supports 23 languages and refuses anything else outright, so nothing could be extracted. An English posting, or the English version of this one, will work."
        case .modelRefusedLanguage(let stage, let detected, let confidence, let listed):
            let percent = Int(confidence * 100)
            if listed {
                return "The on-device model refused this posting during \(stage), reporting it as a language or locale it does not handle. That is not a statement about \(detected), which the detector read at \(percent)% confidence and which the model does list: it is this particular text it would not read. Mixed-language pages and unusual place names both provoke it. Pasting just the job description, without the surrounding page, usually works."
            }
            return "The on-device model refused this posting during \(stage) as a language it does not read. The detector's best guess was \(detected) at \(percent)% confidence, too unsure to refuse up front, and \(detected) is not one of the model's languages. An English version of the posting will work."
        case .tooLongForContext(let stage, let used, let contextSize):
            // Reached only once reading in parts has failed too: past eight parts, or a single
            // line longer than the model's window, which cannot be split without cutting it.
            let size = used > 0 ? "about \(used) tokens" : "more than it can hold"
            return "Even read in parts, this posting is too long for the on-device model during \(stage): it needs \(size), with \(contextSize) to work with. Nothing was analysed rather than analysing only some of it, because work-authorisation wording often sits in the closing lines. Paste just the job description, without the rest of the page, and try again."
        case .guardrailRefused(let stage, let attempts):
            return "The on-device safety system declined to process this posting during \(stage), after \(attempts) attempts. Nothing was extracted for that stage. This is a limit of the model, not a judgement about the job."
        }
    }
}

/// Runs the extraction pipeline over one posting.
///
/// Split into three model calls rather than one (brief 4): the on-device model is small and drops
/// fields on large structs. Eligibility gets a call of its own because it is the field that decides
/// whether the job is worth anything to this user at all (brief 12).
public struct JobExtractor: Sendable {
    /// Below this, OCR has almost certainly failed and the model would be guessing.
    static let minimumUsableCharacters = 120

    public struct Timings: Codable, Sendable {
        public var identityMS: Int = 0
        public var eligibilityMS: Int = 0
        public var requirementsMS: Int = 0
        public var pointsMS: Int = 0
        /// Guardrail refusals that were retried and recovered. Reported so the rate stays visible
        /// instead of disappearing into a retry loop.
        public var guardrailRetries: Int = 0
        public var totalMS: Int { identityMS + eligibilityMS + requirementsMS + pointsMS }
    }

    public struct Result: Sendable {
        public let extraction: JobExtraction
        public let timings: Timings
        /// Stages the safety system refused. Empty on a clean run.
        ///
        /// Named rather than counted, because "eligibility was not read" and "no requirements
        /// were found" mean different things to someone deciding whether to apply.
        public let refusedStages: [String]

        public init(extraction: JobExtraction, timings: Timings, refusedStages: [String] = []) {
            self.extraction = extraction
            self.timings = timings
            self.refusedStages = refusedStages
        }
    }

    public init() {}

    /// Whether payloads open with Prompts.payloadLead. Set only on the retry after the model
    /// refused a posting as a language it does not handle (p16).
    private var leadWithSentence = false

    public func extract(from rawText: String, images: [URL] = []) async throws -> Result {
        let source = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.count >= Self.minimumUsableCharacters else {
            throw ExtractionError.inputTooShort(source.count)
        }
        try Self.assertModelAvailable()

        // Checked before any model call, line by line: an unsupported language is refused by the
        // model with an opaque error part-way through, and judging the whole text at once was
        // swayed by whatever came first - an Instagram screenshot's Indonesian interface made an
        // English posting read as Indonesian at 99% (see LanguageGate.assess).
        let assessment = LanguageGate.assess(source)
        guard assessment.isReadable else {
            throw ExtractionError.unsupportedLanguage(
                detected: assessment.mainUnsupportedLanguage ?? assessment.detection.displayName,
                confidence: 1 - assessment.supportedShare
            )
        }

        do {
            return try await runStages(source: source, images: images, detection: assessment.detection)
        } catch ExtractionError.modelRefusedLanguage {
            // First, the same text with an English sentence before it (p16). Nothing is lost.
            var retrying = self
            retrying.leadWithSentence = true
            do {
                return try await retrying.runStages(source: source, images: images, detection: assessment.detection)
            } catch ExtractionError.modelRefusedLanguage where !assessment.unsupportedLines.isEmpty {
                return try await retrying.withoutUnreadableLines(source, assessment, images: images)
            }
        }
    }

    /// Reads screenshots through OCR for grounding while passing images directly to the model for identity (OS27 hybrid).
    public func extract(from images: [URL]) async throws -> Result {
        let source = try await ScreenshotOCR.recognizeText(at: images)
        return try await extract(from: source, images: images)
    }

    /// Last resort: mostly readable text the model refused even with the lead sentence. Line
    /// detection misreads proper nouns, so doing this up front would have cost postings their
    /// titles and locations for no reason when the model accepts the whole.
    private func withoutUnreadableLines(
        _ source: String,
        _ assessment: LanguageGate.Assessment,
        images: [URL] = []
    ) async throws -> Result {
        let reduced = LanguageGate.removing(assessment.unsupportedLines, from: source)
        let result = try await runStages(source: reduced, images: images, detection: assessment.detection)
        var extraction = result.extraction
        extraction.omittedLines = assessment.unsupportedLines
        extraction.omittedLanguage = assessment.mainUnsupportedLanguage
        return Result(extraction: extraction, timings: result.timings, refusedStages: result.refusedStages)
    }

    private func runStages(
        source: String,
        images: [URL] = [],
        detection: LanguageGate.Detection
    ) async throws -> Result {
        var timings = Timings()
        var retries = 0
        var refused: [String] = []

        // Each stage is allowed to fail on its own. A refusal in one is not evidence about the
        // other two, and discarding their answers because of it throws away work that succeeded
        // and leaves the user with nothing to look at. Measured: a 9015-character posting whose
        // eligibility stage was refused three times took identity's answer down with it and
        // never ran requirements at all.
        //
        // Only a refusal of all three is fatal, because then there is genuinely nothing to show.
        let identity = try await runStage("identity", refused: &refused, retries: &retries,
                                          detection: detection, into: &timings.identityMS) {
            if !images.isEmpty {
                do {
                    return try await self.runIdentity(source: source, images: images)
                } catch {
                    // Fall back to text windows if image reading fails
                    return PostingWindows.mergeIdentity(try await PostingWindows.run(source) {
                        try await self.runIdentity(source: $0)
                    })
                }
            } else {
                return PostingWindows.mergeIdentity(try await PostingWindows.run(source) {
                    try await self.runIdentity(source: $0)
                })
            }
        }
        let eligibility = try await runStage("eligibility", refused: &refused, retries: &retries,
                                             detection: detection, into: &timings.eligibilityMS) {
            PostingWindows.mergeEligibility(try await PostingWindows.run(source) {
                try await self.runEligibility(source: $0)
            })
        }
        let requirements = try await runStage("requirements", refused: &refused, retries: &retries,
                                              detection: detection, into: &timings.requirementsMS) {
            PostingWindows.mergeRequirements(try await PostingWindows.run(source) {
                try await self.runRequirements(source: $0)
            })
        }
        let points = try await runStage("requirementPoints", refused: &refused, retries: &retries,
                                        detection: detection, into: &timings.pointsMS) {
            PostingWindows.mergePoints(try await PostingWindows.run(source) {
                try await self.runRequirementPoints(source: $0)
            })
        }
        timings.guardrailRetries = retries

        if identity == nil, eligibility == nil, requirements == nil, points == nil {
            throw ExtractionError.guardrailRefused(
                stage: refused.joined(separator: ", "), attempts: Self.maxGuardrailAttempts)
        }

        let extraction = assemble(
            identity: identity,
            eligibility: eligibility,
            requirements: requirements,
            points: points,
            source: source
        )
        return Result(extraction: extraction, timings: timings, refusedStages: refused)
    }

    /// Runs one stage, and returns nil rather than throwing when the safety system refuses it.
    ///
    /// Every other error still propagates: a refusal is a known, recoverable outcome of this
    /// model, whereas a context overflow or an unsupported language is a fact about the input
    /// that the user needs told plainly.
    private func runStage<T>(
        _ stage: String,
        refused: inout [String],
        retries: inout Int,
        detection: LanguageGate.Detection,
        into milliseconds: inout Int,
        _ work: @escaping () async throws -> T
    ) async throws -> T? {
        do {
            let (value, elapsed) = try await timed(stage) {
                try await withGuardrailRetry(stage, retries: &retries, detection: detection, work)
            }
            milliseconds = elapsed
            return value
        } catch ExtractionError.guardrailRefused {
            refused.append(stage)
            return nil
        }
    }

    /// Diagnostic entry point: runs only the eligibility stage, with no identity call before it.
    /// Used to check whether a preceding call in the same process changes this stage's answer.
    public struct EligibilityOnly: Sendable {
        public let eligibility: WorkEligibility
        public let regionLabel: String?
        public let signals: [String]
    }

    public func extractEligibilityOnly(from rawText: String) async throws -> EligibilityOnly {
        let source = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.assertModelAvailable()
        let draft = try await runEligibility(source: source)
        let region = draft.regionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return EligibilityOnly(
            eligibility: WorkEligibility(rawValue: draft.eligibility.rawValue) ?? .unclear,
            regionLabel: region.isEmpty ? nil : region,
            signals: draft.signals
        )
    }

    /// Refuses a prompt that will not fit rather than letting it be truncated (brief 10).
    static func assertFits(
        _ stage: String,
        _ instructions: String,
        _ prompt: String,
        _ schema: GenerationSchema
    ) async throws {
        guard let estimate = await ContextBudget.estimate(
            instructions: instructions, prompt: prompt, schema: schema
        ) else { return }
        guard estimate.fits else {
            throw ExtractionError.tooLongForContext(
                stage: stage, used: estimate.used, contextSize: estimate.contextSize
            )
        }
    }

    public static func assertModelAvailable() throws {
        if let explanation = ModelReadiness.explanation() {
            throw ExtractionError.modelUnavailable(explanation)
        }
    }

    // MARK: - Model calls

    /// Low temperature everywhere in this file: extraction is a reading task, not a writing task.
    /// The generative profile belongs to drafting, which is a later phase (brief 2.1).
    private static let extractionOptions = GenerationOptions(temperature: 0.0)

    private func runIdentity(source: String, images: [URL] = []) async throws -> JobIdentityDraft {
        if #available(macOS 27.0, iOS 27.0, *), !images.isEmpty {
            var parts: [Prompt] = [
                Prompt("Below is the job posting captured from screenshot(s). Report what it literally says:\n")
            ]
            for url in images {
                parts.append(Prompt(Attachment(imageURL: url)))
            }
            let prompt = Prompt(parts)
            let session = ModelSessions.session(instructions: Prompts.identity)
            return try await session.respond(
                to: prompt,
                generating: JobIdentityDraft.self,
                options: Self.extractionOptions
            ).content
        } else {
            let prompt = Prompts.postingPayload(source, lead: leadWithSentence)
            try await Self.assertFits("identity", Prompts.identity, prompt, JobIdentityDraft.generationSchema)
            let session = ModelSessions.session(instructions: Prompts.identity)
            return try await session.respond(
                to: prompt,
                generating: JobIdentityDraft.self,
                options: Self.extractionOptions
            ).content
        }
    }

    private func runEligibility(source: String) async throws -> JobEligibilityDraft {
        let prompt = Prompts.eligibilityPayload(source, lead: leadWithSentence)
        try await Self.assertFits("eligibility", Prompts.eligibility, prompt, JobEligibilityDraft.generationSchema)
        let session = ModelSessions.session(instructions: Prompts.eligibility)
        return try await session.respond(
            to: prompt,
            generating: JobEligibilityDraft.self,
            options: Self.extractionOptions
        ).content
    }

    private func runRequirements(source: String) async throws -> JobRequirementsDraft {
        let prompt = Prompts.postingPayload(source, lead: leadWithSentence)
        try await Self.assertFits("requirements", Prompts.requirements, prompt, JobRequirementsDraft.generationSchema)
        let session = ModelSessions.session(instructions: Prompts.requirements)
        return try await session.respond(
            to: prompt,
            generating: JobRequirementsDraft.self,
            options: Self.extractionOptions
        ).content
    }

    private func runRequirementPoints(source: String) async throws -> JobRequirementPointsDraft {
        let prompt = Prompts.postingPayload(source, lead: leadWithSentence)
        try await Self.assertFits("requirementPoints", Prompts.requirementPoints, prompt,
                                  JobRequirementPointsDraft.generationSchema)
        let session = ModelSessions.session(instructions: Prompts.requirementPoints)
        return try await session.respond(
            to: prompt,
            generating: JobRequirementPointsDraft.self,
            options: Self.extractionOptions
        ).content
    }

    /// The guardrail is probabilistic: the same prompt and posting can be accepted on one call and
    /// refused on the next (measured at roughly 1 in 18 for the eligibility stage). Retrying is
    /// therefore worth doing, but a refusal that survives every attempt is reported, never
    /// swallowed (brief 10).
    static let maxGuardrailAttempts = 3

    private func withGuardrailRetry<T>(
        _ stage: String,
        retries: inout Int,
        detection: LanguageGate.Detection,
        _ work: () async throws -> T
    ) async throws -> T {
        var lastError: Error?
        for attempt in 1...Self.maxGuardrailAttempts {
            do {
                return try await work()
            } catch let error as ExtractionError {
                // Already explained. Wrapping it in generationFailed is what put
                // "tooLongForContext(stage: ...)" on screen instead of the sentence written for it.
                throw error
            } catch {
                switch ModelFailure.classify(error) {
                case .guardrail:
                    lastError = error
                    if attempt < Self.maxGuardrailAttempts { retries += 1 }
                case .unsupportedLanguage:
                    // The gate above only refuses when detection was confident, so a refusal can
                    // still arrive here on text the detector was unsure about. Same message either way.
                    throw ExtractionError.modelRefusedLanguage(
                        stage: stage,
                        detected: detection.displayName, confidence: detection.confidence,
                        detectedIsListed: detection.languageCode.map(LanguageGate.modelSupports) ?? false
                    )
                case .contextOverflow(let contextSize, let tokenCount):
                    // The model's own size, not a number written in: OS27 doubled it to 8192.
                    throw ExtractionError.tooLongForContext(
                        stage: stage, used: tokenCount ?? 0,
                        contextSize: contextSize ?? SystemLanguageModel.default.contextSize)
                case .other:
                    throw ExtractionError.generationFailed(stage: stage, underlying: String(describing: error))
                }
            }
        }
        _ = lastError
        throw ExtractionError.guardrailRefused(stage: stage, attempts: Self.maxGuardrailAttempts)
    }

    private func timed<T>(_ stage: String, _ work: () async throws -> T) async throws -> (T, Int) {
        let start = ContinuousClock.now
        do {
            let value = try await work()
            let elapsed = start.duration(to: .now)
            return (value, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000))
        } catch let error as ExtractionError {
            // Already classified, most importantly `guardrailRefused`. Re-wrapping it here would
            // relabel a safety refusal as a generic model failure and hide it from the eval report.
            throw error
        } catch {
            throw ExtractionError.generationFailed(stage: stage, underlying: String(describing: error))
        }
    }

    // MARK: - Assembly

    /// Builds the result from whichever stages returned.
    ///
    /// A nil stage is an absence, never a default. The distinction is the whole safety argument
    /// here: "the posting states no visa requirement" and "we were not allowed to read the visa
    /// section" look identical on screen unless the second says so, and only one of them is
    /// safe to act on (brief 0.1, 12).
    func assemble(
        identity: JobIdentityDraft?,
        eligibility: JobEligibilityDraft?,
        requirements: JobRequirementsDraft?,
        points: JobRequirementPointsDraft? = nil,
        source: String
    ) -> JobExtraction {
        let deterministic = DeterministicExtractor.extract(from: source)

        // Checked against the posting, not trusted. The model answered "Go" and "Kubernetes" for
        // a page that never says Kubernetes, and every other check passed them through.
        var required = RequirementGrounding.keep(requirements?.requiredSkills ?? [], in: source)
        var preferred = RequirementGrounding.keep(requirements?.preferredSkills ?? [], in: source)
        // Same rule as the points below: nothing is preferred unless the posting says so.
        if !Self.statesPreference(source), !preferred.kept.isEmpty {
            required = RequirementGrounding.Result(kept: required.kept + preferred.kept, dropped: required.dropped)
            preferred = RequirementGrounding.Result(kept: [], dropped: preferred.dropped)
        }
        let duties = RequirementGrounding.keep(requirements?.responsibilities ?? [], in: source)
        var requiredPointsKept = RequirementGrounding.keep(points?.requiredPoints ?? [], in: source)
        var preferredPointsKept = RequirementGrounding.keep(points?.preferredPoints ?? [], in: source)
        // "Preferred" is a claim about the posting, and it needs the posting to say it. Set A: in
        // 5 of 14 postings with no preferred section the model filed points as preferred anyway,
        // and the fit tier counts required points only. One way only: a posting that does state a
        // preference keeps the model's split, since this cannot tell which points it covers.
        if !Self.statesPreference(source), !preferredPointsKept.kept.isEmpty {
            requiredPointsKept = RequirementGrounding.Result(
                kept: requiredPointsKept.kept + preferredPointsKept.kept,
                dropped: requiredPointsKept.dropped)
            preferredPointsKept = RequirementGrounding.Result(kept: [], dropped: preferredPointsKept.dropped)
        }
        let dropped = required.dropped + preferred.dropped + duties.dropped
            + requiredPointsKept.dropped + preferredPointsKept.dropped

        let title = identity.flatMap { blankToNil($0.title) }
        let company = identity.flatMap { blankToNil($0.company) }
        let country = identity.flatMap { blankToNil($0.country) }
        // The eligibility call sees the whole posting with region in mind, so its region label
        // wins; the identity call's answer is the fallback.
        let claimedRegion = eligibility.flatMap { blankToNil($0.regionLabel) }
            ?? identity.flatMap { blankToNil($0.regionLabel) }
        // A region label that is not in the posting must never reach `EligibilityGate`. Both
        // failure directions are real: a fabricated "EMEA" filters out a job that is open, and a
        // fabricated "APAC" passes one that is closed. Observed in testing, where the model
        // answered "EMEA" for a posting that never named a region (brief 0.1).
        let regionLabel = SourceGrounding.forQuotedValue(claimedRegion, in: source) == .unclear
            ? nil
            : claimedRegion

        let eligibilityClass: WorkEligibility
        let groundedSignals: [String]
        let decision: EligibilityDecision
        let downgrade: String?

        if let eligibility {
            let claimed = WorkEligibility(rawValue: eligibility.eligibility.rawValue) ?? .unclear
            let validated = EligibilityValidator.validate(
                eligibility: claimed,
                signals: eligibility.signals,
                in: source
            )
            eligibilityClass = validated.eligibility
            groundedSignals = validated.signals
            downgrade = validated.downgradeReason
            decision = EligibilityGate.decide(
                eligibility: eligibilityClass,
                regionLabel: regionLabel,
                signals: groundedSignals
            )
        } else {
            // needsReview, never pass. A refusal says nothing about the posting, and a posting
            // that was never read must not be presented as one that raised no objection.
            eligibilityClass = .unclear
            groundedSignals = []
            downgrade = nil
            decision = EligibilityDecision(
                outcome: .needsReview,
                eligibility: .unclear,
                regionCoverage: nil,
                reason: "The on-device safety system declined to read this posting for hiring reach, so it was not classified. Nothing was assumed in its place: read the posting's own wording on work authorisation before applying.",
                signals: [])
        }

        let remoteScope = identity.flatMap { RemoteScope(rawValue: $0.remoteScope.rawValue) } ?? .unspecified
        let workplaceType = identity.flatMap { WorkplaceType(rawValue: $0.workplaceType.rawValue) }
        let employmentType = identity.flatMap { EmploymentType(rawValue: $0.employmentType.rawValue) } ?? .unspecified
        let seniority = identity.flatMap { Seniority(rawValue: $0.seniority.rawValue) } ?? .unspecified

        var confidence: [String: Confidence] = [
            "title": SourceGrounding.forQuotedValue(title, in: source),
            "company": SourceGrounding.forQuotedValue(company, in: source),
            "country": SourceGrounding.forQuotedValue(country, in: source),
            "regionLabel": SourceGrounding.forQuotedValue(regionLabel, in: source),
            "eligibility": eligibility == nil
                ? .notFound
                : SourceGrounding.forEligibility(
                    eligibilityClass, signals: groundedSignals, in: source
                ),
            // A posting that says only "Remote" must land on unspecified/unclear, never on
            // worldwide (brief 4).
            "remoteScope": remoteScope == .unspecified ? .unclear : .likely,
            // These three carry no quotable surface form, so they cannot be grounded against the
            // text the way the string fields are. `likely` is the honest ceiling for them.
            "workplaceType": workplaceType == nil ? .notFound : .likely,
            "employmentType": employmentType == .unspecified ? .notFound : .likely,
            "seniority": seniority == .unspecified ? .notFound : .likely,
            // Regex-extracted: the value is literally a slice of the source, or it is absent.
            "salaryMin": deterministic.salaryMin == nil ? .notFound : .confirmed,
            "salaryMax": deterministic.salaryMax == nil ? .notFound : .confirmed,
            "currency": deterministic.currency == nil ? .notFound : .confirmed,
            "salaryPeriod": deterministic.salaryPeriod == .unspecified ? .notFound : .confirmed,
            "applyDeadline": deterministic.applyDeadline == nil ? .notFound : .confirmed,
            "applyURL": deterministic.applyURL == nil ? .notFound : .confirmed,
        ]
        confidence["requiredSkills"] = listConfidence(required.kept, in: source)
        confidence["preferredSkills"] = listConfidence(preferred.kept, in: source)
        // Grounded like the skill lists rather than assumed. Responsibilities are what resume
        // tailoring reads to understand what the company actually wants done (brief 16), so an
        // invented duty would propagate straight into a resume bullet. No hand labeling can
        // check this - full sentences cannot be exact-matched - but grounding can (brief 0.1).
        confidence["responsibilities"] = listConfidence(duties.kept, in: source)

        return JobExtraction(
            title: title,
            company: company,
            workplaceType: workplaceType,
            remoteScope: remoteScope,
            country: country,
            regionLabel: regionLabel,
            eligibility: eligibilityClass,
            eligibilitySignals: groundedSignals,
            employmentType: employmentType,
            seniority: seniority,
            salaryMin: deterministic.salaryMin,
            salaryMax: deterministic.salaryMax,
            currency: deterministic.currency,
            salaryPeriod: deterministic.salaryPeriod,
            applyDeadline: deterministic.applyDeadline,
            requiredSkills: required.kept,
            preferredSkills: preferred.kept,
            responsibilities: duties.kept,
            requiredPoints: requiredPointsKept.kept,
            preferredPoints: preferredPointsKept.kept,
            applyURL: deterministic.applyURL,
            droppedRequirements: dropped,
            closedNotice: DeterministicExtractor.closedNotice(in: source),
            confidenceByField: confidence,
            eligibilityDecision: decision,
            eligibilityDowngrade: downgrade
        )
    }

    static let preferenceMarkers = [
        #"\bpreferred\b"#, #"\bnice[\s-]to[\s-]haves?\b"#, #"\bgood[\s-]to[\s-]have\b"#,
        #"\bbonus\b"#, #"\b(is\s+)?an?\s+plus\b"#, #"\bdesirable\b"#, #"\badvantage(ous)?\b"#,
        #"\bideally\b"#, #"\boptional\b"#, #"\bnot\s+required\b"#,
    ]

    static func statesPreference(_ source: String) -> Bool {
        preferenceMarkers.contains {
            source.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private func listConfidence(_ values: [String], in source: String) -> Confidence {
        guard !values.isEmpty else { return .notFound }
        let grounded = values.filter { SourceGrounding.forQuotedValue($0, in: source) != .unclear }
        if grounded.count == values.count { return .confirmed }
        return grounded.isEmpty ? .unclear : .likely
    }

    private func blankToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
