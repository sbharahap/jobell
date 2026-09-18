import Foundation
import FoundationModels

/// Guided-generation types (brief 10: never parse JSON out of free text).
///
/// Shape constraints come straight from brief 4: the on-device model is small (~3B),
/// so these stay flat, shallow, and uniquely named, and the extraction is split across
/// three calls instead of one 18-field struct. No generic @Generable types anywhere.

@Generable
enum GenWorkplaceType: String, CaseIterable {
    case remote, hybrid, onsite
}

@Generable
enum GenRemoteScope: String, CaseIterable {
    case worldwide, country, region, unspecified
}

@Generable
enum GenEmploymentType: String, CaseIterable {
    case fullTime, partTime, contract, internship, temporary, unspecified
}

@Generable
enum GenSeniority: String, CaseIterable {
    case entry, junior, mid, senior, lead, principal, unspecified
}

@Generable
enum GenWorkEligibility: String, CaseIterable {
    case openWorldwide, worldwideWithConstraints, regionLocked, needsWorkAuthorization, unclear
}

/// Call 1 of 3: who and what.
@Generable
struct JobIdentityDraft {
    @Guide(description: "Job title exactly as written in the posting")
    let title: String

    @Guide(description: "Hiring company name exactly as written")
    let company: String

    @Guide(description: "Whether the work is done remotely, on site, or a mix")
    let workplaceType: GenWorkplaceType

    @Guide(description: "How wide the remote hiring is. Use unspecified when the posting says only 'Remote' without naming any country or region. Never guess worldwide.")
    let remoteScope: GenRemoteScope

    @Guide(description: "Country named by the posting, or empty string if none is named")
    let country: String

    @Guide(description: "Region named by the posting such as EMEA, APAC, LATAM, or empty string if none is named")
    let regionLabel: String

    let employmentType: GenEmploymentType
    let seniority: GenSeniority
}

/// Call 2 of 3: the field that decides everything for this user (brief 12).
/// Given its own call and its own instructions because it carries the most weight.
@Generable
struct JobEligibilityDraft {
    // Deliberately no @Guide on `eligibility`. An earlier version described it as the
    // "work authorization class", and that phrase alone pushed the model to answer
    // needsWorkAuthorization on postings that said nothing of the kind, including one that
    // offered visa sponsorship. The label definitions live in the instructions; repeating a
    // slanted summary of them here only biases the choice.
    let eligibility: GenWorkEligibility

    @Guide(description: "Region or country the posting names for hiring, such as EMEA or APAC. Empty string when none is named.")
    let regionLabel: String

    @Guide(description: "Sentences copied word for word from the posting. Copy exactly; do not paraphrase.")
    let signals: [String]
}

/// Call 3 of 3: what the job asks for.
@Generable
struct JobRequirementsDraft {
    @Guide(description: "Skills and technologies the posting states as required")
    let requiredSkills: [String]

    @Guide(description: "Skills the posting states as preferred, nice to have, or a bonus")
    let preferredSkills: [String]

    @Guide(description: "Main duties of the role")
    let responsibilities: [String]
}

/// Call 4: the requirement points themselves, as short phrases.
///
/// A call of its own rather than two more lists on `JobRequirementsDraft`: that stage already
/// ran out of context at 4090 and 4091 of 4096 tokens on two set A postings, and output tokens
/// count against the same window.
@Generable
struct JobRequirementPointsDraft {
    @Guide(description: "One short phrase per required point, in the posting's own words")
    let requiredPoints: [String]

    @Guide(description: "One short phrase per preferred or nice-to-have point, in the posting's own words")
    let preferredPoints: [String]
}

@Generable
enum GenSkillClassification: String, CaseIterable {
    case evidenced, notEvidenced
}

/// One skill judged against evidence. Flat, uniquely named, and asked for one skill at a time
/// rather than as a list, because brief 4 and 6 both warn that this model drops fields on large
/// structs and loops on repeated similar types.
@Generable
struct SkillJudgementDraft {
    @Guide(description: "How well the evidence supports this requirement")
    let classification: GenSkillClassification

    @Guide(description: "Ids of the evidence passages that support the answer, copied exactly from the ones provided. Empty when none do.")
    let evidenceIds: [String]

    @Guide(description: "One sentence saying what in the evidence supports this, or what is missing")
    let rationale: String
}

/// One proposed rewrite. Flat and single, never a list: brief 4 and 6 both warn that this model
/// drops fields on large structs, and a list of near-identical rewrites is the worst case for it.
@Generable
struct ResumeLineDraft {
    @Guide(description: "The rewritten line. Use only facts already present in the original line or the evidence passages.")
    let proposedText: String

    @Guide(description: "Ids of the evidence passages every fact in the rewrite comes from, copied exactly from the ones provided")
    let evidenceIds: [String]

    @Guide(description: "One sentence saying why this wording suits the job posting better")
    let reason: String
}
