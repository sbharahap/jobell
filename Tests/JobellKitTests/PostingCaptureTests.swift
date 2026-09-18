import Foundation
import SwiftData
import Testing
@testable import JobellKit

/// Covers the step that turns an analysed posting into a tracked one (brief 13, 17).
///
/// The widget can only be as honest as what is written here: a company name invented at this
/// point would look like the model had read it, and a date invented here would become a
/// reminder. So the tests are mostly about absence surviving the trip.
@Suite("Posting capture")
struct PostingCaptureTests {
    private func extraction(
        title: String? = "AI Engineer",
        company: String? = "Gojek",
        deadline: String? = "2026-09-12",
        applyURL: String? = "https://example.com/apply"
    ) -> JobExtraction {
        JobExtraction(
            title: title,
            company: company,
            workplaceType: nil,
            remoteScope: nil,
            country: nil,
            regionLabel: nil,
            eligibility: .unclear,
            eligibilitySignals: [],
            employmentType: nil,
            seniority: nil,
            salaryMin: nil,
            salaryMax: nil,
            currency: nil,
            salaryPeriod: .unspecified,
            applyDeadline: deadline,
            requiredSkills: [],
            preferredSkills: [],
            responsibilities: [],
            applyURL: applyURL,
            confidenceByField: [:],
            eligibilityDecision: EligibilityDecision(
                outcome: .pass, eligibility: .unclear,
                regionCoverage: nil, reason: "", signals: []),
            eligibilityDowngrade: nil)
    }

    private func store() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("capture-\(UUID().uuidString).store")
        return url
    }

    @Test("the same posting text always gets the same id")
    func identifierIsStable() {
        let text = "We are hiring an AI Engineer at Gojek. Apply by 2026-09-12."
        #expect(PostingCapture.identifier(forSource: text)
            == PostingCapture.identifier(forSource: text))
    }

    @Test("two different postings get different ids")
    func identifierSeparatesPostings() {
        #expect(PostingCapture.identifier(forSource: "AI Engineer at Gojek")
            != PostingCapture.identifier(forSource: "ML Engineer at Tokopedia"))
    }

    /// Text pasted twice from the same page differs in whitespace far more often than it differs
    /// in content, and a leading newline must not produce a second copy in the widget.
    @Test("whitespace differences do not create a second posting")
    func identifierIgnoresWhitespace() {
        #expect(PostingCapture.identifier(forSource: "AI  Engineer\n\nat Gojek")
            == PostingCapture.identifier(forSource: " AI Engineer at Gojek "))
    }

    @Test("a posting that names no deadline is stored without one")
    func absentDeadlineStaysAbsent() {
        let record = PostingCapture.record(
            from: extraction(deadline: nil), source: "text", sourceKind: "paste")
        #expect(record.applyDeadline == nil)
        #expect(record.deadlineDate == nil)
    }

    /// The one that matters most: a missing company must not become a plausible-looking one.
    @Test("a posting that names no company is stored with none")
    func absentCompanyIsNotInvented() {
        let record = PostingCapture.record(
            from: extraction(company: nil), source: "text", sourceKind: "paste")
        #expect(record.company.isEmpty)
    }

    @Test("tracking the same posting twice leaves one row")
    func trackingIsIdempotent() throws {
        let url = try store()
        let first = PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste")
        let second = PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste")
        try PostingStore.track(first, at: url)
        try PostingStore.track(second, at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).count == 1)
    }

    /// Re-analysing a posting is a read, not an undo. If tracking cleared `appliedAt`, a posting
    /// the user had already applied to would reappear in the widget as work still to do.
    @Test("re-tracking an applied posting does not mark it unapplied again")
    func trackingPreservesApplied() throws {
        let url = try store()
        let record = PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste")
        try PostingStore.track(record, at: url)
        try PostingStore.markApplied(id: record.id, at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).isEmpty)

        let again = PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste")
        try PostingStore.track(again, at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).isEmpty)
    }

    /// Re-analysing after the posting was edited should correct the stored copy, otherwise the
    /// widget keeps showing a deadline the posting no longer states.
    @Test("re-tracking updates the fields that changed")
    func trackingUpdatesFields() throws {
        let url = try store()
        try PostingStore.track(
            PostingCapture.record(
                from: extraction(deadline: "2026-09-12"), source: "same", sourceKind: "paste"),
            at: url)
        try PostingStore.track(
            PostingCapture.record(
                from: extraction(deadline: nil), source: "same", sourceKind: "paste"),
            at: url)

        let stored = try #require(try PostingStore.unapplied(at: url, limit: 10).first)
        #expect(stored.deadline == nil)
    }

    /// Analysing keeps a posting in the history, but only Track puts it in the widget.
    @Test("an analysed posting is in the history but not in the widget")
    func rememberedIsNotTracked() throws {
        let url = try store()
        try PostingStore.remember(PostingCapture.record(from: extraction(), source: "read", sourceKind: "paste"), at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).isEmpty)
        #expect(try PostingStore.history(at: url).map(\.isTracked) == [false])
    }

    @Test("reading a tracked posting again keeps it tracked")
    func rememberKeepsTracking() throws {
        let url = try store()
        try PostingStore.track(PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste"), at: url)
        try PostingStore.remember(PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste"), at: url)
        #expect(try PostingStore.unapplied(at: url, limit: 10).count == 1)
    }

    /// What lets a posting read on the iPhone be opened on the Mac without reading it again.
    @Test("a saved posting opens with its text and analysis")
    func savedPostingOpens() throws {
        let url = try store()
        let record = PostingCapture.record(
            from: extraction(company: nil), source: "AI Engineer posting", sourceKind: "screenshot",
            refusedStages: ["eligibility"])
        try PostingStore.remember(record, at: url)
        let capture = try #require(try PostingStore.capture(id: record.id, at: url))
        #expect(capture.postingText == "AI Engineer posting")
        #expect(capture.kind == "screenshot")
        #expect(capture.extraction.company == nil)
        #expect(capture.refusedStages == ["eligibility"])
    }

    @Test("a removed posting is gone from the history and the widget")
    func deleteRemoves() throws {
        let url = try store()
        let record = PostingCapture.record(from: extraction(), source: "gone", sourceKind: "paste")
        try PostingStore.track(record, at: url)
        try PostingStore.delete(id: record.id, at: url)
        #expect(try PostingStore.history(at: url).isEmpty)
        #expect(try PostingStore.unapplied(at: url, limit: 10).isEmpty)
    }

    @Test("the source kind is recorded, so a posting can be traced back to how it arrived")
    func sourceKindIsKept() {
        let record = PostingCapture.record(from: extraction(), source: "t", sourceKind: "screenshot")
        #expect(record.source == "screenshot")
    }
}

/// The AirDrop route from the iPhone to the Mac (decided 2026-09-17).
@Suite("Posting transfer")
struct PostingTransferTests {
    private func extraction(company: String? = "Gojek", title: String? = "AI Engineer") -> JobExtraction {
        JobExtraction(
            title: title, company: company, workplaceType: nil, remoteScope: nil, country: nil,
            regionLabel: nil, eligibility: .unclear, eligibilitySignals: [], employmentType: nil,
            seniority: nil, salaryMin: nil, salaryMax: nil, currency: nil, salaryPeriod: .unspecified,
            applyDeadline: "2026-10-01", requiredSkills: ["PyTorch"], preferredSkills: [],
            responsibilities: [], applyURL: nil, confidenceByField: [:],
            eligibilityDecision: EligibilityDecision(
                outcome: .pass, eligibility: .unclear, regionCoverage: nil, reason: "", signals: []),
            eligibilityDowngrade: nil)
    }

    private func store() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("transfer-\(UUID().uuidString).store")
    }

    @Test("a posting sent from one store arrives whole in another")
    func roundTrip() throws {
        let phone = store(), mac = store()
        let record = PostingCapture.record(from: extraction(), source: "posting text", sourceKind: "screenshot",
                                           refusedStages: ["eligibility"])
        try PostingStore.track(record, at: phone)
        try PostingStore.setReminder("EXT-1", forPostingID: record.id, at: phone)

        let data = try PostingTransfer.make(id: record.id, at: phone).encoded()
        let id = try PostingTransfer.decode(data).save(at: mac)

        #expect(id == record.id)
        let received = try #require(try PostingStore.snapshot(id: id, at: mac))
        #expect(received.isTracked)
        #expect(received.reminderID == "EXT-1")
        let capture = try #require(try PostingStore.capture(id: id, at: mac))
        #expect(capture.postingText == "posting text")
        #expect(capture.extraction.requiredSkills == ["PyTorch"])
        #expect(capture.refusedStages == ["eligibility"])
    }

    /// Sending an older copy must not undo what the Mac already knows.
    @Test("receiving a posting never marks it unapplied or untracked")
    func progressOnlyMovesForward() throws {
        let mac = store()
        let record = PostingCapture.record(from: extraction(), source: "same", sourceKind: "paste")
        try PostingStore.track(record, at: mac)
        try PostingStore.markApplied(id: record.id, at: mac)

        var older = try PostingTransfer.make(id: record.id, at: mac)
        older.isTracked = false
        older.appliedAt = nil
        try older.save(at: mac)

        let snapshot = try #require(try PostingStore.snapshot(id: record.id, at: mac))
        #expect(snapshot.isTracked)
        #expect(snapshot.appliedAt != nil)
    }

    @Test("a file from a newer Jobell is named as newer, not as damaged")
    func newerFormat() {
        let data = Data(#"{"format": 99}"#.utf8)
        #expect(throws: PostingTransfer.TransferError.self) { try PostingTransfer.decode(data) }
        do { _ = try PostingTransfer.decode(data) } catch {
            #expect((error as? PostingTransfer.TransferError).map { if case .newerFormat = $0 { true } else { false } } == true)
        }
    }

    @Test("the file name comes from the posting, without characters a name cannot hold")
    func fileName() throws {
        let transfer = PostingTransfer(
            format: 1, postingText: "", kind: "paste", extraction: extraction(company: "A/B: Labs", title: "ML Engineer"),
            refusedStages: [], isTracked: false, appliedAt: nil, reminderID: nil, capturedAt: Date(), capturedOn: "iPhone")
        #expect(transfer.fileName == "AB Labs - ML Engineer.jobell")
    }
}
