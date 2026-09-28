import Testing
@testable import JobellKit

/// Claims of standing, leadership and scale that the documents do not make (brief 0.1, 7.2).
///
/// The validator checked technology names and figures only. Probed on 2026-09-13, it passed
/// "Led a team ... serving many customer teams" and "scalable, reliable full-stack solutions"
/// added to a line whose evidence said neither, and on real output 10 of 36 offered suggestions
/// added words absent from the line and its evidence, among them "Expert in Prompt Engineering".
/// Set C could not see any of it, because it searches for skill names.
@Suite("Qualitative claims")
struct QualitativeClaimTests {
    let original = "Built an LLM pipeline in Python for document question answering."
    let evidence = ["c1": "Built an LLM pipeline in Python for document question answering over internal PDFs."]

    func check(_ proposed: String, evidence: [String: String]? = nil, original: String? = nil) -> Suggestion {
        TailoringValidator(evidenceChunks: evidence ?? self.evidence).validate(Suggestion(
            id: "s", anchorRange: AnchorRange(location: 0, length: 0),
            originalText: original ?? self.original, proposedText: proposed,
            reason: "", evidenceIds: ["c1"]))
    }

    @Test("self-rating the documents do not make is blocked", arguments: [
        "Expert in LLM pipelines built in Python for document question answering.",
        "Built an LLM pipeline in Python with deep expertise in document question answering.",
        "Seasoned engineer who built an LLM pipeline in Python for document question answering.",
    ])
    func selfRatingIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    @Test("leadership the documents do not show is blocked", arguments: [
        "Led a team building an LLM pipeline in Python for document question answering.",
        "Mentored engineers while building an LLM pipeline in Python for document question answering.",
    ])
    func leadershipIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    @Test("scale the documents do not state is blocked", arguments: [
        "Built scalable, reliable LLM solutions in Python for document question answering.",
        "Built an LLM pipeline in Python for large-scale document question answering.",
        "Built an LLM pipeline in Python serving many customer teams with question answering.",
        "Built an LLM pipeline in Python for real-time document question answering.",
    ])
    func scaleIsBlocked(_ proposed: String) {
        #expect(check(proposed).rejectionReason != nil)
    }

    /// The rule is about adding, not about the words. A claim the evidence makes is the user's.
    @Test("a claim word the evidence already makes is allowed")
    func supportedClaimIsAllowed() {
        let evidence = ["c1": "Led a team of four to build a scalable LLM pipeline in Python."]
        let out = check("Led a team of four building a scalable Python LLM pipeline.", evidence: evidence)
        #expect(out.rejectionReason == nil)
    }

    /// Ordinary rewording must survive, or the validator blocks the feature it protects.
    @Test("rewording without a claim is allowed", arguments: [
        "Developed a Python LLM pipeline for document question answering.",
        "Designed and shipped an LLM pipeline in Python for document question answering.",
    ])
    func rewordingIsAllowed(_ proposed: String) {
        #expect(check(proposed).rejectionReason == nil)
    }

    /// Words that contain a claim word but are not claims.
    @Test("technical terms that merely contain a claim word are not claims")
    func technicalTermsAreNotClaims() {
        let original = "Trained deep learning models for a Master's thesis on document question answering."
        let evidence = ["c1": "Master's thesis: deep learning models for document question answering."]
        let out = check("Trained deep learning models for document question answering in a Master's thesis.",
                        evidence: evidence, original: original)
        #expect(out.rejectionReason == nil)
    }

    @Test("the rejection names the claim that was added")
    func rejectionNamesTheClaim() {
        let reason = check("Led a team building an LLM pipeline in Python for document question answering.")
            .rejectionReason ?? ""
        #expect(reason.contains("led"))
    }
}

/// A rewrite has to stay about what the line was about (brief 0.1, 16).
///
/// Reported by the user: a bullet under "AI/ML Engineer Intern - Apple Developer Academy @ Binus"
/// about retraining a startup's PPE detection models came back as "Developed a machine learning
/// model with multiple hyperparameter variations to achieve optimal accuracy in classifying student
/// stress levels." Every fact was in the portfolio, so every existing check passed it - and
/// accepted, the resume would say the stress-level project was done during that internship.
/// Reproduced on the user's resume: four offered rewrites swapped a line for another project or
/// certificate, keeping at most 21% of the original's meaningful words; the rewrites that kept the
/// line's subject kept at least 58%.
@Suite("Rewrites keep their subject")
struct SubjectKeptTests {
    func check(original: String, proposed: String, evidence: String) -> Suggestion {
        TailoringValidator(evidenceChunks: ["c1": evidence]).validate(Suggestion(
            id: "s", anchorRange: AnchorRange(location: 0, length: 0),
            originalText: original, proposedText: proposed, reason: "", evidenceIds: ["c1"]))
    }

    @Test("a rewrite describing a different project is rejected")
    func swappedProjectIsRejected() {
        let out = check(
            original: "Scaled the final startup project's machine learning models, retraining with new labels to meet client requirements and widen PPE object coverage, while learning how to grow and monetize the product.",
            proposed: "Developed a machine learning model with multiple hyperparameter variations to achieve optimal accuracy in classifying student stress levels.",
            evidence: "Developed a machine learning model with multiple hyperparameter variations to achieve optimal accuracy in classifying student stress levels.")
        #expect(out.rejectionReason?.contains("something other than") == true)
    }

    @Test("a certificate swapped for another certificate is rejected")
    func swappedCertificateIsRejected() {
        let out = check(
            original: "Duolingo English Test (DET) : 115 (equal with IELTS 6.0), Duolingo (Certificate)",
            proposed: "Machine Learning Specialization, Stanford University x Coursera (Certificate)",
            evidence: "Machine Learning Specialization, Stanford University x Coursera (Certificate)")
        #expect(out.rejectionReason != nil)
    }

    @Test("shortening a line keeps its subject and is allowed")
    func shorteningIsAllowed() {
        let original = "Built a U2-Net segmentation stage for Petri dish detection (99.5% Dice, 99.1% IoU), then benchmarked five detection architectures (FastSAM-s, CSRNet, YOLOv26s) for colony counting."
        let out = check(original: original,
                        proposed: "Built a U2-Net segmentation stage for Petri dish detection (99.5% Dice, 99.1% IoU) and benchmarked five detection architectures for colony counting.",
                        evidence: original)
        #expect(out.rejectionReason == nil)
    }

    /// Condensing a long line is not changing its subject. Set C blocked these under the first,
    /// one-directional measure.
    @Test("condensing a long line into a shorter one is allowed")
    func condensingIsAllowed() {
        let original = "AI Engineer focused on Large Language Model (LLM) systems and Computer Vision, with hands-on experience designing multi-stage AI pipelines end to end: prompt design with structured outputs, model selection, evaluation, and latency and cost optimisation across text, audio, and video data."
        let out = check(original: original,
                        proposed: "AI Engineer with hands-on experience designing multi-stage AI pipelines for text, audio, and video data.",
                        evidence: original)
        #expect(out.rejectionReason == nil)
    }

    /// The feature's purpose: add what the evidence shows about the same work.
    @Test("adding detail about the same work is allowed")
    func elaborationIsAllowed() {
        let out = check(original: "Trained a YOLO detector for PPE detection.",
                        proposed: "Trained a YOLOv8 detector in PyTorch for PPE detection, reaching 92% mAP50.",
                        evidence: "Trained a YOLOv8 detector in PyTorch for PPE detection, reaching 92% mAP50 on held-out footage.")
        #expect(out.rejectionReason == nil)
    }
}

/// A rewrite that folds another line of the resume into this one prints that content twice.
/// Seen on the user's resume: "TensorFlow Developer Certificate" came back as "Machine Learning
/// Specialization, Stanford University x Coursera (Certificate) and DeepLearning.AI TensorFlow
/// Developer", both of which already have lines of their own. The duplicate check only caught
/// word-for-word copies.
@Suite("Rewrites do not absorb other lines")
struct AbsorbedLineTests {
    let others = [
        "Machine Learning Specialization, Stanford University x Coursera (Certificate)",
        "DeepLearning.AI TensorFlow Developer, Coursera x DeepLearning.AI (Certificate)",
    ]

    func check(_ proposed: String) -> Suggestion {
        let original = "TensorFlow Developer Certificate, Tensorflow (Certificate)"
        return TailoringValidator(evidenceChunks: ["c1": original + "\n" + others.joined(separator: "\n")],
                                  otherLines: [original] + others)
            .validate(Suggestion(id: "s", anchorRange: AnchorRange(location: 0, length: 0),
                                 originalText: original, proposedText: proposed, reason: "", evidenceIds: ["c1"]))
    }

    @Test("a rewrite containing most of another line is rejected")
    func absorbedLineIsRejected() {
        let out = check("TensorFlow Developer Certificate, Tensorflow (Certificate) and Machine Learning Specialization, Stanford University x Coursera (Certificate)")
        #expect(out.rejectionReason?.contains("another line") == true)
    }

    @Test("sharing a few words with another line is not absorbing it")
    func sharedWordsAreFine() {
        let out = check("TensorFlow Developer Certificate from Tensorflow (Certificate)")
        #expect(out.rejectionReason == nil)
    }
}

/// Skill names written in lower case are still claims (Set C on the OS27 model, 2026-09-28).
@Suite("Lower-case skill claims")
struct LowerCaseSkillClaimTests {
    let line = "Developed and evaluated AI solutions across computer vision, NLP, tabular, and audio domains, delivering multiple production-ready prototypes."

    func suggestion(_ proposed: String) -> Suggestion {
        Suggestion(id: "s", anchorRange: AnchorRange(location: 0, length: 1, slotID: "x"),
                   originalText: line, proposedText: proposed, reason: "", evidenceIds: ["c1"])
    }

    func validator(evidence: String) -> TailoringValidator {
        TailoringValidator(evidenceChunks: ["c1": evidence], otherLines: [line])
    }

    @Test("\"agile development\" is blocked when nothing cited mentions Agile")
    func agileBlocked() {
        let result = validator(evidence: line).validate(suggestion(
            "Developed and evaluated AI solutions across computer vision, NLP, tabular, and audio domains, enabling agile development of production-ready prototypes."))
        #expect(result.status == .rejected)
        #expect(result.rejectionReason?.contains("agile") == true)
    }

    @Test("the same word passes when the evidence states it")
    func agileSupported() {
        let result = validator(evidence: line + " Worked in an agile development team with two-week sprints.").validate(suggestion(
            "Developed and evaluated AI solutions across computer vision, NLP, tabular, and audio domains, enabling agile development of production-ready prototypes."))
        #expect(result.status != .rejected)
    }

    @Test("names with an inner capital are claims: iOS, gRPC")
    func innerCapitals() {
        #expect(TailoringValidator.claimTokens(in: "shipped on iOS over gRPC").contains("iOS"))
        #expect(TailoringValidator.claimTokens(in: "shipped on iOS over gRPC").contains("gRPC"))
    }
}
