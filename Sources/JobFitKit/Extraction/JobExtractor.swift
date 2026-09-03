import Foundation
import FoundationModels

public enum ExtractionError: Error, LocalizedError {
    case modelUnavailable(String)
    case inputTooShort(Int)
    case generationFailed(stage: String, underlying: String)
    case guardrailRefused(stage: String, attempts: Int)
    case tooLongForContext(stage: String, used: Int, contextSize: Int)
    case unsupportedLanguage(detected: String, confidence: Double)

    public var errorDescription: String? {
        switch self {
        case .modelUnavailable(let reason):
            return "The on-device model is unavailable: \(reason)"
        case .inputTooShort(let count):
            return "Only \(count) characters of posting text were found. That is too little to analyse. Try a fuller screenshot or paste the posting text."
        case .generationFailed(let stage, let underlying):
            // Brief 10: report model failures honestly rather than returning an empty result.
            return "The model failed during \(stage): \(underlying)"
        case .unsupportedLanguage(let detected, let confidence):
            return "This posting appears to be written in \(detected), and the on-device model does not read that language. It supports 23 languages and refuses anything else outright, so nothing could be extracted. Detection confidence \(Int(confidence * 100))%. An English posting, or the English version of this one, will work."
        case .tooLongForContext(let stage, let used, let contextSize):
            return "This posting needs about \(used) tokens for \(stage), and the on-device model has \(contextSize) to work with. Nothing was analysed: cutting the posting short would risk dropping a work-authorization requirement in the closing lines. Try fewer screenshots covering just the job description, or paste the posting text without the page furniture."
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
        /// Guardrail refusals that were retried and recovered. Reported so the rate stays visible
        /// instead of disappearing into a retry loop.
        public var guardrailRetries: Int = 0
        public var totalMS: Int { identityMS + eligibilityMS + requirementsMS }
    }

    public struct Result: Sendable {
        public let extraction: JobExtraction
        public let timings: Timings
    }

    public init() {}

    public func extract(from rawText: String) async throws -> Result {
        let source = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.count >= Self.minimumUsableCharacters else {
            throw ExtractionError.inputTooShort(source.count)
        }
        try Self.assertModelAvailable()

        // Checked before any model call: an unsupported language is refused by the model with an
        // opaque error part-way through, and saying so up front costs nothing and explains itself.
        let detection = LanguageGate.detect(source)
        guard detection.isSupported else {
            throw ExtractionError.unsupportedLanguage(
                detected: detection.displayName, confidence: detection.confidence
            )
        }
        // Detection is not always sure: one Indonesian posting read 0.56 and one English posting
        // read 0.57, so no threshold separates them. Uncertain text is attempted, and the model's
        // own refusal is caught in `withGuardrailRetry` and reported in the same words.

        var timings = Timings()
        var retries = 0

        let (identity, identityMS) = try await timed("identity") {
            try await withGuardrailRetry("identity", retries: &retries, detection: detection) {
                try await runIdentity(source: source)
            }
        }
        timings.identityMS = identityMS

        let (eligibility, eligibilityMS) = try await timed("eligibility") {
            try await withGuardrailRetry("eligibility", retries: &retries, detection: detection) {
                try await runEligibility(source: source)
            }
        }
        timings.eligibilityMS = eligibilityMS

        let (requirements, requirementsMS) = try await timed("requirements") {
            try await withGuardrailRetry("requirements", retries: &retries, detection: detection) {
                try await runRequirements(source: source)
            }
        }
        timings.requirementsMS = requirementsMS
        timings.guardrailRetries = retries

        let extraction = assemble(
            identity: identity,
            eligibility: eligibility,
            requirements: requirements,
            source: source
        )
        return Result(extraction: extraction, timings: timings)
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
        switch SystemLanguageModel.default.availability {
        case .available:
            return
        case .unavailable(let reason):
            throw ExtractionError.modelUnavailable(String(describing: reason))
        @unknown default:
            throw ExtractionError.modelUnavailable("unknown reason")
        }
    }

    // MARK: - Model calls

    /// Low temperature everywhere in this file: extraction is a reading task, not a writing task.
    /// The generative profile belongs to drafting, which is a later phase (brief 2.1).
    private static let extractionOptions = GenerationOptions(temperature: 0.0)

    private func runIdentity(source: String) async throws -> JobIdentityDraft {
        let prompt = Prompts.postingPayload(source)
        try await Self.assertFits("identity", Prompts.identity, prompt, JobIdentityDraft.generationSchema)
        let session = LanguageModelSession(instructions: Prompts.identity)
        return try await session.respond(
            to: prompt,
            generating: JobIdentityDraft.self,
            options: Self.extractionOptions
        ).content
    }

    private func runEligibility(source: String) async throws -> JobEligibilityDraft {
        let prompt = Prompts.eligibilityPayload(source)
        try await Self.assertFits("eligibility", Prompts.eligibility, prompt, JobEligibilityDraft.generationSchema)
        let session = LanguageModelSession(instructions: Prompts.eligibility)
        return try await session.respond(
            to: prompt,
            generating: JobEligibilityDraft.self,
            options: Self.extractionOptions
        ).content
    }

    private func runRequirements(source: String) async throws -> JobRequirementsDraft {
        let prompt = Prompts.postingPayload(source)
        try await Self.assertFits("requirements", Prompts.requirements, prompt, JobRequirementsDraft.generationSchema)
        let session = LanguageModelSession(instructions: Prompts.requirements)
        return try await session.respond(
            to: prompt,
            generating: JobRequirementsDraft.self,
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
            } catch let error where Self.isGuardrailRefusal(error) {
                lastError = error
                if attempt < Self.maxGuardrailAttempts { retries += 1 }
            } catch let error as LanguageModelSession.GenerationError {
                // The gate above only refuses when detection was confident, so a refusal can
                // still arrive here on text the detector was unsure about. Same message either way.
                if case .unsupportedLanguageOrLocale = error {
                    throw ExtractionError.unsupportedLanguage(
                        detected: detection.displayName, confidence: detection.confidence
                    )
                }
                throw ExtractionError.generationFailed(stage: stage, underlying: String(describing: error))
            } catch {
                throw ExtractionError.generationFailed(stage: stage, underlying: String(describing: error))
            }
        }
        _ = lastError
        throw ExtractionError.guardrailRefused(stage: stage, attempts: Self.maxGuardrailAttempts)
    }

    private static func isGuardrailRefusal(_ error: Error) -> Bool {
        guard let generationError = error as? LanguageModelSession.GenerationError else { return false }
        switch generationError {
        case .guardrailViolation, .refusal:
            return true
        default:
            return false
        }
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

    private func assemble(
        identity: JobIdentityDraft,
        eligibility: JobEligibilityDraft,
        requirements: JobRequirementsDraft,
        source: String
    ) -> JobExtraction {
        let deterministic = DeterministicExtractor.extract(from: source)

        let title = blankToNil(identity.title)
        let company = blankToNil(identity.company)
        let country = blankToNil(identity.country)
        // The eligibility call sees the whole posting with region in mind, so its region label
        // wins; the identity call's answer is the fallback.
        let claimedRegion = blankToNil(eligibility.regionLabel) ?? blankToNil(identity.regionLabel)
        // A region label that is not in the posting must never reach `EligibilityGate`. Both
        // failure directions are real: a fabricated "EMEA" filters out a job that is open, and a
        // fabricated "APAC" passes one that is closed. Observed in testing, where the model
        // answered "EMEA" for a posting that never named a region (brief 0.1).
        let regionLabel = SourceGrounding.forQuotedValue(claimedRegion, in: source) == .unclear
            ? nil
            : claimedRegion

        let claimed = WorkEligibility(rawValue: eligibility.eligibility.rawValue) ?? .unclear
        let validated = EligibilityValidator.validate(
            eligibility: claimed,
            signals: eligibility.signals,
            in: source
        )
        let eligibilityClass = validated.eligibility
        let groundedSignals = validated.signals
        let decision = EligibilityGate.decide(
            eligibility: eligibilityClass,
            regionLabel: regionLabel,
            signals: groundedSignals
        )

        let remoteScope = RemoteScope(rawValue: identity.remoteScope.rawValue) ?? .unspecified
        let workplaceType = WorkplaceType(rawValue: identity.workplaceType.rawValue)
        let employmentType = EmploymentType(rawValue: identity.employmentType.rawValue) ?? .unspecified
        let seniority = Seniority(rawValue: identity.seniority.rawValue) ?? .unspecified

        var confidence: [String: Confidence] = [
            "title": SourceGrounding.forQuotedValue(title, in: source),
            "company": SourceGrounding.forQuotedValue(company, in: source),
            "country": SourceGrounding.forQuotedValue(country, in: source),
            "regionLabel": SourceGrounding.forQuotedValue(regionLabel, in: source),
            "eligibility": SourceGrounding.forEligibility(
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
        confidence["requiredSkills"] = listConfidence(requirements.requiredSkills, in: source)
        confidence["preferredSkills"] = listConfidence(requirements.preferredSkills, in: source)
        // Grounded like the skill lists rather than assumed. Responsibilities are what resume
        // tailoring reads to understand what the company actually wants done (brief 16), so an
        // invented duty would propagate straight into a resume bullet. No hand labeling can
        // check this - full sentences cannot be exact-matched - but grounding can (brief 0.1).
        confidence["responsibilities"] = listConfidence(requirements.responsibilities, in: source)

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
            requiredSkills: requirements.requiredSkills,
            preferredSkills: requirements.preferredSkills,
            responsibilities: requirements.responsibilities,
            applyURL: deterministic.applyURL,
            confidenceByField: confidence,
            eligibilityDecision: decision,
            eligibilityDowngrade: validated.downgradeReason
        )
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
