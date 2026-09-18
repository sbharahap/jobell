import Foundation
import Testing
@testable import JobellKit

/// Covers what a reminder is allowed to be scheduled for (brief 0.1, 13).
///
/// Every test here is about a date the system must refuse to invent. A reminder is an alarm the
/// user will act on days from now, when the posting is no longer in front of them, so a date
/// guessed here is worse than no reminder at all: it produces confident, wrong urgency.
@Suite("Reminder planning")
struct ReminderPlannerTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }

    private func date(_ iso: String) -> Date {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withFullDate]
        parser.timeZone = calendar.timeZone
        return parser.date(from: iso)!
    }

    private func plan(
        deadline: String?, lead: ReminderPlanner.Lead, manual: Date? = nil, now: String = "2026-09-10"
    ) throws -> ReminderPlan {
        try ReminderPlanner.plan(
            title: "AI Engineer", company: "Gojek", deadline: deadline,
            applyURL: "https://example.com/apply", lead: lead, manualDate: manual,
            now: date(now), calendar: calendar)
    }

    @Test("three days before a stated deadline lands three days before it")
    func threeDaysBefore() throws {
        let result = try plan(deadline: "2026-09-20", lead: .threeDays)
        #expect(calendar.dateComponents([.year, .month, .day], from: result.due)
            == DateComponents(year: 2026, month: 9, day: 17))
    }

    @Test("one day before a stated deadline lands the day before it")
    func oneDayBefore() throws {
        let result = try plan(deadline: "2026-09-20", lead: .oneDay)
        #expect(calendar.dateComponents([.year, .month, .day], from: result.due)
            == DateComponents(year: 2026, month: 9, day: 19))
    }

    /// The rule the whole feature turns on. Most remote postings roll and state no closing date,
    /// and a reminder invented for one would be an alarm about a deadline that does not exist.
    @Test("a posting with no deadline cannot be scheduled from one")
    func noDeadlineIsRefused() {
        #expect(throws: ReminderPlanner.PlanError.self) {
            try plan(deadline: nil, lead: .threeDays)
        }
        #expect(throws: ReminderPlanner.PlanError.self) {
            try plan(deadline: nil, lead: .oneDay)
        }
    }

    /// A date the user typed is theirs, not the model's, so a posting without a deadline can
    /// still be reminded about. That is the whole point of offering manual.
    @Test("a date the user chose works without any deadline in the posting")
    func manualNeedsNoDeadline() throws {
        let result = try plan(deadline: nil, lead: .manual, manual: date("2026-09-15"))
        #expect(calendar.dateComponents([.year, .month, .day], from: result.due)
            == DateComponents(year: 2026, month: 9, day: 15))
    }

    @Test("manual with no date chosen is refused rather than defaulted")
    func manualWithoutADateIsRefused() {
        #expect(throws: ReminderPlanner.PlanError.self) {
            try plan(deadline: "2026-09-20", lead: .manual, manual: nil)
        }
    }

    /// Silently moving it to tomorrow would be inventing a date, and the user would never know
    /// their reminder fires at a time they did not choose.
    @Test("a reminder that would fall in the past is refused, not nudged forward")
    func pastIsRefused() {
        #expect(throws: ReminderPlanner.PlanError.self) {
            try plan(deadline: "2026-09-11", lead: .threeDays)
        }
    }

    @Test("a deadline the app cannot parse is refused rather than guessed at")
    func unparsableDeadlineIsRefused() {
        #expect(throws: ReminderPlanner.PlanError.self) {
            try plan(deadline: "sometime in October", lead: .oneDay)
        }
    }

    /// The reminder has to make sense on its own: it fires days later, in an app that knows
    /// nothing about this one.
    @Test("the reminder names the job and carries the deadline and the link")
    func reminderCarriesItsContext() throws {
        let result = try plan(deadline: "2026-09-20", lead: .threeDays)
        #expect(result.title.contains("AI Engineer"))
        #expect(result.title.contains("Gojek"))
        #expect(result.notes.contains("2026-09-20"))
        #expect(result.notes.contains("https://example.com/apply"))
    }

    /// A reminder due at midnight is a reminder for the night before.
    @Test("reminders are due in the morning, not at midnight")
    func remindersAreDueInTheMorning() throws {
        let result = try plan(deadline: "2026-09-20", lead: .threeDays)
        #expect(calendar.component(.hour, from: result.due) == 9)
    }
}

/// Covers the reminder identifier stored against a posting (brief 13).
@Suite("Reminder storage")
struct ReminderStorageTests {
    private func store() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("reminder-\(UUID().uuidString).store")
    }

    private func extraction() -> JobExtraction {
        JobExtraction(
            title: "AI Engineer", company: "Gojek", workplaceType: nil, remoteScope: nil,
            country: nil, regionLabel: nil, eligibility: .unclear, eligibilitySignals: [],
            employmentType: nil, seniority: nil, salaryMin: nil, salaryMax: nil, currency: nil,
            salaryPeriod: .unspecified, applyDeadline: "2026-09-20", requiredSkills: [],
            preferredSkills: [], responsibilities: [], applyURL: nil,
            confidenceByField: [:],
            eligibilityDecision: EligibilityDecision(
                outcome: .pass, eligibility: .unclear, regionCoverage: nil,
                reason: "", signals: []),
            eligibilityDowngrade: nil)
    }

    @Test("a reminder identifier survives being written and read back")
    func identifierRoundTrips() throws {
        let url = store()
        let record = PostingCapture.record(from: extraction(), source: "x", sourceKind: "paste")
        try PostingStore.track(record, at: url)
        try PostingStore.setReminder("REM-1", forPostingID: record.id, at: url)

        let read = try #require(try PostingStore.snapshot(id: record.id, at: url))
        #expect(read.reminderID == "REM-1")
        #expect(read.deadline != nil)
    }

    /// Re-tracking must not wipe the reminder, or a posting analysed twice would quietly lose
    /// the alarm the user set on it.
    @Test("re-tracking a posting keeps its reminder")
    func reTrackingKeepsTheReminder() throws {
        let url = store()
        let record = PostingCapture.record(from: extraction(), source: "x", sourceKind: "paste")
        try PostingStore.track(record, at: url)
        try PostingStore.setReminder("REM-1", forPostingID: record.id, at: url)
        try PostingStore.track(
            PostingCapture.record(from: extraction(), source: "x", sourceKind: "paste"), at: url)

        #expect(try PostingStore.snapshot(id: record.id, at: url)?.reminderID == "REM-1")
    }
}
