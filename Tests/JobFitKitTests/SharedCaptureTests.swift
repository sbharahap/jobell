import Foundation
import Testing
@testable import JobFitKit

/// The share sheet hands its analysis to the app through a file (decision 6).
@Suite("Shared capture")
struct SharedCaptureTests {
    func extraction() -> JobExtraction {
        var e = JobExtraction(
            title: "GenAI Engineer", company: "Magic Compass Limited", workplaceType: nil, remoteScope: nil,
            country: nil, regionLabel: nil, eligibility: .unclear, eligibilitySignals: [],
            employmentType: nil, seniority: nil, salaryMin: nil, salaryMax: nil, currency: nil,
            salaryPeriod: .unspecified, applyDeadline: nil, requiredSkills: ["Python"],
            preferredSkills: [], responsibilities: [], applyURL: nil, confidenceByField: [:],
            eligibilityDecision: EligibilityDecision(outcome: .needsReview, eligibility: .unclear,
                                                     regionCoverage: nil, reason: "", signals: []),
            eligibilityDowngrade: nil)
        e.requiredPoints = ["1-3 years building AI applications"]
        e.closedNotice = "This job post is closed and the position is probably filled."
        return e
    }

    var url: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("capture-\(UUID().uuidString).json") }

    /// Everything the app needs to show the analysis without running it again.
    @Test("a capture survives the trip with its analysis intact")
    func roundTrip() throws {
        let file = url
        try SharedCapture(postingText: "posting", kind: "screenshot", extraction: extraction(),
                          refusedStages: ["eligibility"], tracked: true).save(to: file)
        let read = try #require(SharedCapture.take(from: file))
        #expect(read.extraction.requiredPoints == ["1-3 years building AI applications"])
        #expect(read.extraction.closedNotice?.contains("closed") == true)
        #expect(read.refusedStages == ["eligibility"])
        #expect(read.tracked)
        #expect(read.result.refusedStages == ["eligibility"])
    }

    /// Loaded exactly once; a second look finds nothing, so reopening the app does not reload it.
    @Test("taking a capture removes it")
    func takeRemoves() throws {
        let file = url
        try SharedCapture(postingText: "p", kind: "text", extraction: extraction(), refusedStages: []).save(to: file)
        #expect(SharedCapture.take(from: file) != nil)
        #expect(SharedCapture.take(from: file) == nil)
    }

    @Test("with nothing waiting, there is nothing to take")
    func emptyInbox() {
        #expect(SharedCapture.take(from: url) == nil)
    }
}
