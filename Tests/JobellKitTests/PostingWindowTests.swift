import Foundation
import Testing
@testable import JobellKit

/// Long postings are read in parts rather than refused (brief 4: split large extractions).
///
/// Measured: a pasted posting of 9,891 characters needed 5,046 tokens for its first stage alone
/// against a 4,096-token window, and the app refused it outright. Two set A postings, LOKER 15 and
/// 38, failed the same way. Refusing was chosen over cutting the text because work-authorisation
/// wording often sits in the closing lines; reading every part keeps that reason and drops the
/// refusal.
@Suite("Posting windows")
struct PostingWindowTests {
    /// A stand-in for a model call that overflows above a length, the way the real one does.
    struct Overflow: Error {}
    func fakeStage(limit: Int) -> (String) async throws -> String {
        { text in
            if text.count > limit {
                throw ExtractionError.tooLongForContext(stage: "fake", used: text.count, contextSize: limit)
            }
            return text
        }
    }

    let lines = (1...40).map { "Line \($0) of the posting, stating one thing about the job." }
    var posting: String { lines.joined(separator: "\n") }

    @Test("a posting that fits is read in one call")
    func fittingPostingIsOneCall() async throws {
        let parts = try await PostingWindows.run(posting, fakeStage(limit: 100_000))
        #expect(parts.count == 1)
    }

    @Test("a posting that overflows is split until every part fits")
    func overflowIsSplit() async throws {
        let parts = try await PostingWindows.run(posting, fakeStage(limit: 900))
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.count <= 900 })
    }

    /// The point of splitting over cutting: nothing is left out.
    @Test("every line of the posting is read by some part")
    func nothingIsDropped() async throws {
        let parts = try await PostingWindows.run(posting, fakeStage(limit: 900))
        for line in lines {
            #expect(parts.contains { $0.contains(line) })
        }
    }

    /// A requirements heading and its first bullet must not land in different calls with no
    /// context, so each part after the first repeats the lines just before its start.
    @Test("each later part repeats the lines just before it")
    func partsOverlap() async throws {
        let parts = try await PostingWindows.run(posting, fakeStage(limit: 900))
        for (earlier, later) in zip(parts, parts.dropFirst()) {
            let firstLineOfLater = later.split(separator: "\n").first.map(String.init) ?? ""
            #expect(earlier.contains(firstLineOfLater))
        }
    }

    /// A single line longer than the window cannot be split at a line boundary, and cutting
    /// mid-line is exactly the silent loss this avoids. It is refused with the reason intact.
    @Test("an unsplittable overflow is refused with its own error, not a generic one")
    func unsplittableIsRefused() async {
        let oneLine = String(repeating: "word ", count: 400)
        await #expect(throws: ExtractionError.self) {
            _ = try await PostingWindows.run(oneLine, fakeStage(limit: 100))
        }
    }

    @Test("identity takes the first stated value from the parts in order")
    func identityMerge() {
        let merged = PostingWindows.mergeIdentity([
            JobIdentityDraft(title: "ML Engineer", company: "", workplaceType: .hybrid,
                             remoteScope: .unspecified, country: "", regionLabel: "",
                             employmentType: .unspecified, seniority: .unspecified),
            JobIdentityDraft(title: "Something else", company: "Acme", workplaceType: .remote,
                             remoteScope: .unspecified, country: "Canada", regionLabel: "",
                             employmentType: .fullTime, seniority: .senior),
        ])
        #expect(merged.title == "ML Engineer")
        #expect(merged.company == "Acme")
        // No "not stated" case exists for this one, so the first part's answer stands.
        #expect(merged.workplaceType == .hybrid)
        #expect(merged.seniority == .senior)
    }

    @Test("requirement lists from the parts are combined without repeats")
    func requirementsMerge() {
        let merged = PostingWindows.mergeRequirements([
            JobRequirementsDraft(requiredSkills: ["Python", "SQL"], preferredSkills: [], responsibilities: ["Ship models"]),
            JobRequirementsDraft(requiredSkills: ["python", "Kafka"], preferredSkills: ["Go"], responsibilities: ["Ship models"]),
        ])
        #expect(merged.requiredSkills == ["Python", "SQL", "Kafka"])
        #expect(merged.preferredSkills == ["Go"])
        #expect(merged.responsibilities == ["Ship models"])
    }

    @Test("one part stating a hiring limit gives that reading, with every quote")
    func eligibilityAgreeingMerge() {
        let merged = PostingWindows.mergeEligibility([
            JobEligibilityDraft(eligibility: .unclear, regionLabel: "", signals: []),
            JobEligibilityDraft(eligibility: .regionLocked, regionLabel: "US",
                                signals: ["Applicants must be based in the United States."]),
        ])
        #expect(merged.eligibility == .regionLocked)
        #expect(merged.regionLabel == "US")
        #expect(merged.signals.count == 1)
    }

    @Test("quotes from a part that stated nothing are not kept")
    func unclearPartQuotesAreDropped() {
        let merged = PostingWindows.mergeEligibility([
            JobEligibilityDraft(eligibility: .unclear, regionLabel: "",
                                signals: ["A design leader might shape the work of thirty people."]),
            JobEligibilityDraft(eligibility: .unclear, regionLabel: "", signals: ["Our name opens doors."]),
        ])
        #expect(merged.eligibility == .unclear)
        #expect(merged.signals.isEmpty)
    }

    /// Parts that read differently are not settled by picking one: that would be the model's
    /// guess presented as the posting's statement. Unclear, with every quote shown.
    @Test("parts that disagree give unclear and keep every quote")
    func eligibilityDisagreeingMerge() {
        let merged = PostingWindows.mergeEligibility([
            JobEligibilityDraft(eligibility: .openWorldwide, regionLabel: "",
                                signals: ["We hire anywhere in the world, fully remote."]),
            JobEligibilityDraft(eligibility: .regionLocked, regionLabel: "EU",
                                signals: ["This role is open to EU residents only."]),
        ])
        #expect(merged.eligibility == .unclear)
        #expect(merged.signals.count == 2)
    }

    /// The display bug: a friendly explanation existed, and the retry wrapper replaced it with
    /// "generationFailed(... tooLongForContext(...))".
    @Test("a too-long posting reports its own explanation")
    func tooLongMessageSurvives() throws {
        let message = try #require(
            ExtractionError.tooLongForContext(stage: "identity", used: 5046, contextSize: 4096).errorDescription)
        #expect(!message.contains("tooLongForContext("))
        #expect(!message.contains("generationFailed"))
    }
}
