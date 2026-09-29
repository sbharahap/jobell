import Foundation
import FoundationModels

/// Prompt text, versioned. Every eval report records `Prompts.version` so a change in the
/// numbers can be traced back to a change in the prompt (brief 7.3).
public enum Prompts {
    /// Prompt history, kept because the numbers only mean something next to the prompt that
    /// produced them (brief 7.3):
    ///
    /// - p1 framed eligibility around the user's own right to work. The on-device safety guardrail
    ///   refused it every time. That framing was wrong anyway: the model should read what the
    ///   posting states, and `EligibilityGate` should apply the user's situation in code.
    /// - p2 classified the posting instead, but packed every rule into `instructions` and was still
    ///   refused 6 times out of 6. The guardrail is probabilistic and responds to how much
    ///   immigration-adjacent language sits in the instructions.
    /// - p3 keeps the label definitions in `instructions` and moves the reading guidance into the
    ///   user turn next to the posting. Refusals dropped to roughly 1 call in 18, which
    ///   `JobExtractor` retries and, if they persist, reports rather than hides.
    /// - p4 fixes two ordering mistakes in p3. Visa sponsorship is now checked before
    ///   `regionLocked`, because brief 12 says a sponsorship offer must not be discarded just
    ///   because the posting also names a location. And a list of countries the team already
    ///   lives in is stated not to be a hiring limit, which had been turning a fully distributed
    ///   company into `regionLocked`.
    /// - p5 removes the words "Indonesian and English" from the reading guide. The model was
    ///   copying "Indonesia" out of the guide into `regionLabel` for postings that never mention
    ///   it. Naming a country anywhere in the prompt invites it into the answer.
    /// - p6 comes from the first fixture-set eval run. `employmentType` scored 0.0 and `seniority`
    ///   0.5 because the model answered fullTime and senior for postings that stated neither,
    ///   so both are now told to answer unspecified when the posting is silent. `requiredSkills`
    ///   scored 0.095 because the model copied requirement sentences ("4+ years backend
    ///   experience") instead of naming skills, so that instruction now asks for names.
    /// - p7 adds the `entry` seniority level and tells the model how it differs from `junior`.
    ///   Indonesian postings commonly advertise "fresh graduate" and "entry level" roles, and
    ///   folding those into `junior` would lose a distinction the user cares about.
    /// - p8 repairs two seniority faults the p7 run exposed. Offering `entry` made it attractive
    ///   on postings that name no level at all, and p6's "do not infer a level from years of
    ///   experience" had been over-applied to the title as well, so "Senior Backend Engineer"
    ///   came back `unspecified`. A level word in the title is the posting stating the level.
    /// - p9 drops the `intern` seniority case to match the enum the brief now fixes. An
    ///   internship is a kind of employment rather than a level, and it is already carried by
    ///   `EmploymentType.internship`.
    /// - p10 removes the remaining mentions of Indonesian from the prompts. v1 covers only the
    ///   languages the model reads and Indonesian is not one of them, so the instruction was
    ///   dead weight. It was also a live risk: p5 already showed that naming a country in a
    ///   prompt invites it into the answer, and these lines named one three times.
    /// - p11 adds skill matching. Written after its validator and the validator's tests, in
    ///   that order, as brief 10 requires: the prompt is asked to satisfy a guarantee that
    ///   already exists rather than the guarantee being written to match whatever the prompt
    ///   happened to produce.
    /// - p12 sharpens gap against unknown. The first run answered unknown for Kubernetes and
    ///   Rust while its own rationale said "none of the passages mention" them, which is the
    ///   definition of gap. That matters beyond tidiness: the tier reports gaps as "you do not
    ///   have this" and unknowns as "we could not check", and a model that says the second when
    ///   it means the first makes the system look blind instead of informative.
    /// - p13 drops to two classes. strong against partial could not be defended: nothing in a
    ///   resume bullet says whether someone's Python is strong or partial, and brief 6 computes
    ///   the same tier for both, so the distinction was inviting the reader to believe in a
    ///   judgement the system cannot make. gap against unknown was the fault p12 was still
    ///   fighting, and it disappears with the class rather than being argued into the model.
    /// - p14 adds resume tailoring. Written after its validator and that validator's tests, as
    ///   brief 10 requires. The prompt does not plead with the model to avoid inventing: set B
    ///   measured that it claimed evidence for 48 of 48 skills the documents do not contain, so
    ///   a request is worth nothing here and only the validator is load-bearing.
    /// - p15 adds a fourth call for requirement points as phrases (option A, chosen 2026-09-13).
    ///   p6 told the model to name skills rather than copy sentences, and set A later measured
    ///   the cost with the labeler's own bullets as the key: 56% of bullets caught, the misses
    ///   being every point without a technology in it. The names call is unchanged, so what set
    ///   B and set C were measured on still exists; the points are added beside it.
    /// - p16 adds a plain English lead sentence, used only when the model refuses a posting as a
    ///   language it does not handle. It refused four set A postings - LOKER 3, 4, 9 and 10,
    ///   English LinkedIn and job-board pages - deterministically, and the user's English UNDP
    ///   posting from Instagram the same way. Bisected on LOKER 4: the refusal followed the
    ///   opening, a header of short fragments around "Jakarta, Jakarta, Indonesia"; the same text
    ///   with that line elsewhere, or any English sentence first, was accepted. Leading every
    ///   payload with it read all four, but changed answers on postings that never needed it:
    ///   on the same 42, point recall fell 0.735 to 0.706, LOKER 34's points collapsing into
    /// - p17 tunes tailoring instructions for Apple Foundation Models in OS27. The newer on-device
    ///   model frequently added posting technologies not in evidence ("aligned with AWS"),
    ///   substituted whole projects from evidence instead of editing the bullet (failing subject
    ///   retention), folded other resume bullets in, or inserted bracketed chunk IDs directly into
    ///   the proposed text. Explicit rules prevent inserting citations into proposedText, mandate
    ///   preserving the line's subject and format (keeping skill lists as skill lists), forbid
    ///   borrowing requirements from the posting that the candidate does not have, and forbid
    ///   unsupported standing words.
    public static let version = "p17"

    static let payloadLead = "Below is the text of a job posting, captured from a web page or a screenshot, including whatever the page showed around it."

    static func postingPayload(_ source: String, lead: Bool = false) -> String {
        (lead ? "\(payloadLead)\n\n" : "") + "JOB POSTING:\n\n\(source)"
    }

    static let identity = """
    You read one job posting and report what it literally says.

    Rules:
    - Copy values from the posting. Never invent a value that is not there.
    - When the posting does not state something, return an empty string rather than a guess.
    - remoteScope is unspecified unless the posting names a country or a region. A posting that \
    says only "Remote" is unspecified. Never answer worldwide just because the job is remote.
    - country is the country the posting names for the role, not the address in a company \
    boilerplate footer.
    - employmentType is unspecified unless the posting states it. Do not infer fullTime from the \
    absence of any other wording.
    - seniority comes from a level the posting names. A level word in the job title counts: \
    "Senior Backend Engineer" is senior, "Lead Designer" is lead. So does a stated level in the \
    body, such as calling the role entry level or inviting fresh graduates.
    - If no level is named anywhere, seniority is unspecified. A number of years of experience \
    is not a level: "5+ years of experience" on its own is unspecified, not senior.
    """

    /// Label definitions only. Everything about *how* to read stays in `eligibilityReadingGuide`
    /// below: concentrating this material in `instructions` is what triggered the guardrail in p2.
    static let eligibility = """
    You label one job posting with the hiring reach it states. Work through the labels in order \
    and stop at the first one that fits.

    1. needsWorkAuthorization: the posting says an applicant must already hold the legal right to \
    work in a named country.
    2. worldwideWithConstraints: the posting offers to sponsor a work visa, or it says it hires \
    in any country while attaching a condition such as required timezone overlap or excluded \
    countries. An offer to sponsor belongs here even when the posting also names a location.
    3. regionLocked: the posting limits who it can hire to a named region or country. Use this \
    even when it says it hires anywhere inside that region.
    4. openWorldwide: the posting says it hires in any country, with no condition and no limit.
    5. unclear: the posting does not say where it can hire from.

    What does not count as a limit on hiring:
    - A list of countries the team already lives in, or a count of how many countries it spans. \
    That describes the company, not who it can hire.
    - An office address or a headquarters location.
    - The word "Remote" on its own. A posting whose only location wording is "Remote" is unclear.

    Do not infer reach from the absence of a restriction.

    In signals, copy the exact sentences from the posting that support your label, word for word. \
    If there are none, return an empty list.
    """

    /// Sits in the user turn, immediately before the posting, where it stays in view while the
    /// model reads. The same words in `instructions` both raised refusals and, when they did get
    /// through, were applied less consistently.
    static let eligibilityReadingGuide = """
    Read the entire posting including the closing paragraphs, where requirements are often stated \
    last. A specific stated requirement outweighs general welcoming language elsewhere. Do not \
    label from the title or location line alone. A posting may be written in more than one \
    language; read all of it.
    """

    /// Lets the CLI report the token budget of every stage for a real posting, so an input that
    /// is close to the limit can be spotted before it is labeled rather than after it fails.
    public static func debugStages(for source: String) -> [(String, String, String, GenerationSchema)] {
        [
            ("identity", identity, postingPayload(source), JobIdentityDraft.generationSchema),
            ("eligibility", eligibility, eligibilityPayload(source), JobEligibilityDraft.generationSchema),
            ("requirements", requirements, postingPayload(source), JobRequirementsDraft.generationSchema),
            ("requirementPoints", requirementPoints, postingPayload(source), JobRequirementPointsDraft.generationSchema),
        ]
    }

    public static var debugEligibilityInstructions: String { eligibility }
    public static var debugEligibilityReadingGuide: String { eligibilityReadingGuide }

    static func eligibilityPayload(_ source: String, lead: Bool = false) -> String {
        (lead ? "\(payloadLead)\n\n" : "") + "\(eligibilityReadingGuide)\n\nJOB POSTING:\n\n\(source)"
    }

    /// Judges one requirement against retrieved evidence.
    ///
    /// Deliberately does not ask the model to be careful about inventing evidence. It is asked
    /// for its reading, and `EvidenceValidator` then checks every citation against the real
    /// chunks and downgrades anything unsupported. A prompt is a request; the validator is the
    /// guarantee (brief 0.1).
    static let skillJudgement = """
    You decide whether a candidate's own documents show a job requirement.

    You are given the requirement and a numbered set of passages from the candidate's documents.
    Judge only from those passages. You know nothing else about this person.

    Answer with one of two:
    - evidenced: a passage shows this requirement, or shows something specific enough to
    demonstrate it. A passage naming YOLOv8 shows computer vision.
    - notEvidenced: no passage shows it.

    You are describing the passages, not the person. "evidenced" means the documents show this
    requirement, not that the candidate is good at it.

    Rules:
    - Cite the id of every passage you relied on, copied exactly as given. An answer of
    evidenced with no citation will be rejected.
    - Cite only passages that show the requirement or something specific that demonstrates it. A
    passage that merely sounds similar is not support.
    - You cannot judge how long someone has done something. If a requirement asks for a number of
    years, answer for the skill itself and say in the rationale that the passages do not state
    a duration.
    - The rationale is one sentence naming what in the passage decided it.
    """

    static func skillJudgementPayload(skill: String, evidence: [(id: String, text: String)]) -> String {
        let passages = evidence
            .map { "[\($0.id)] \($0.text)" }
            .joined(separator: "\n\n")
        return """
        REQUIREMENT:
        \(skill)

        EVIDENCE PASSAGES:
        \(passages)
        """
    }

    /// Rewrites one resume line for one posting.
    ///
    /// Kept short on purpose. Every fact in the output is checked against the cited evidence by
    /// `TailoringValidator` afterwards, so the prompt asks for a good rewrite rather than
    /// negotiating about honesty, which brief 0.1 says is enforced in code and not in wording.
    static let resumeLine = """
    You rewrite one line of a resume so it speaks to a particular job posting.

    You are given the line as it stands, what the posting asks for, and passages from the
    candidate's own documents.

    Rules:
    - proposedText must contain only the resume line text itself. Never put passage IDs, \
    brackets, or citations (like [id]) inside proposedText. Record passage IDs only in evidenceIds.
    - Keep the exact subject, action, and format of the original line. If the line is a list of \
    skills, keep it as a list of skills; if it describes a specific project or role, keep that same \
    project or role. Never replace this line with another project or line from the candidate's history.
    - Never copy or add technologies, tools, or requirements from the posting that are not already \
    in the original line or provided passages. Never say "aligned with", "knowledge of", or mention a \
    technology the candidate's line and provided passages do not explicitly state.
    - Use only technologies, tools, numbers, and facts that are literally present in THE RESUME LINE \
    AS IT STANDS or in the provided PASSAGES. Do not mention technologies or achievements from memory \
    that are not in the provided passages.
    - Do not add standing, buzzwords, or scale claims (such as "expert", "scalable", "efficient", \
    "optimized", "production-ready", "real-time") unless the original line or provided passages \
    already state that exact word.
    - You may reorder, re-emphasise, and tighten wording. Leading with what the posting cares \
    about is the point of the exercise.
    - Keep it one line, about the same length as the original line.
    - Cite the id of every passage a fact came from in evidenceIds, copied exactly as given.
    - If the line already suits the posting, or if the candidate's provided passages do not show \
    the requested skills for this line, return the original line unchanged.
    """

    static func resumeLinePayload(
        line: String, requirement: String, evidence: [(id: String, text: String)]
    ) -> String {
        let passages = evidence.map { "[\($0.id)] \($0.text)" }.joined(separator: "\n\n")
        return """
        THE POSTING ASKS FOR:
        \(requirement)

        THE RESUME LINE AS IT STANDS:
        \(line)

        PASSAGES FROM THE CANDIDATE'S DOCUMENTS:
        \(passages)
        """
    }

    static let requirementPoints = """
    You list the points that make up a job posting's requirements.

    Rules:
    - One entry per bullet or sentence the posting lists as a requirement or qualification. Do \
    not merge two points into one, and do not split one point into several.
    - Keep the posting's own words in their order. Shorten only by dropping filler such as \
    "Experience with", "Proven", "Strong", "Solid understanding of" or "etc".
    - Keep every technology and number the point states, such as "3+ years" or "React, TypeScript".
    - requiredPoints are the ones stated as required or as a must. preferredPoints are the ones \
    stated as preferred, nice to have, or a bonus. When the posting separates neither, put \
    everything in requiredPoints.
    - Leave out the duties of the role, benefits, the company description, legal notices and \
    how to apply.
    - Never add a point the posting does not state. Return an empty list rather than inventing.
    """

    static let requirements = """
    You list what a job posting asks for.

    Rules:
    - Name each skill or technology on its own: "Go", "PostgreSQL", "Kubernetes". Do not copy \
    whole requirement sentences. "4+ years of backend experience with Go and Kafka" contributes \
    "Go" and "Kafka", not the sentence.
    - Split a requirement that lists alternatives into separate entries: "Go or Java" contributes \
    both "Go" and "Java".
    - Do not add skills the posting does not mention.
    - requiredSkills are the ones stated as required or as a must. preferredSkills are the ones \
    stated as preferred, nice to have, or a bonus.
    - When the posting separates neither, put everything in requiredSkills and leave \
    preferredSkills empty.
    - Return an empty list rather than inventing entries.
    """
}
