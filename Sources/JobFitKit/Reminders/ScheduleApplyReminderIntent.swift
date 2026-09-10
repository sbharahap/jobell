import AppIntents
import Foundation

/// The lead time, as something the system can offer in a list (brief 13).
public enum ReminderLeadChoice: String, AppEnum, Sendable {
    case threeDays
    case oneDay

    public static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Reminder timing")
    public static let caseDisplayRepresentations: [ReminderLeadChoice: DisplayRepresentation] = [
        .threeDays: "3 days before the deadline",
        .oneDay: "1 day before the deadline",
    ]

    var lead: ReminderPlanner.Lead { self == .threeDays ? .threeDays : .oneDay }
}

/// Schedules a reminder to apply, from outside the app (brief 13, 17).
///
/// Only the two deadline-relative choices are offered here. A manual date belongs to a screen
/// where the user can see a date picker; asking for one through an intent parameter invites
/// exactly the invented date the rest of this feature refuses to produce.
public struct ScheduleApplyReminderIntent: AppIntent {
    public static let title: LocalizedStringResource = "Remind me to apply"
    public static let description = IntentDescription(
        "Adds a reminder before a job's closing date. Only works for postings that state one.")
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Job")
    public var postingID: String

    @Parameter(title: "When")
    public var when: ReminderLeadChoice

    public init() {}

    public init(postingID: String, when: ReminderLeadChoice) {
        self.postingID = postingID
        self.when = when
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = KnowledgeStore.defaultURL()
        guard let posting = try PostingStore.snapshot(id: postingID, at: store) else {
            throw ReminderIntentError.unknownPosting
        }

        let plan = try ReminderPlanner.plan(
            title: posting.title,
            company: posting.company,
            deadline: posting.deadline.map(Self.isoDay),
            applyURL: posting.applyURL,
            lead: when.lead,
            manualDate: nil)

        // Asked before anything is written. The reminder lands in the user's own Reminders app,
        // which this app does not own, so it is not ours to add unannounced (brief 0.5).
        try await requestConfirmation(
            result: .result(dialog: IntentDialog(
                "Add a reminder for \(plan.title) on \(Self.readable(plan.due))?")),
            confirmationActionName: .set)

        let identifier = try await ReminderService()
            .schedule(plan, replacing: posting.reminderID)
        try PostingStore.setReminder(identifier, forPostingID: postingID, at: store)

        return .result(dialog: IntentDialog("Reminder set for \(Self.readable(plan.due))."))
    }

    static func isoDay(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }

    static func readable(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

public enum ReminderIntentError: Error, LocalizedError {
    case unknownPosting

    public var errorDescription: String? {
        switch self {
        case .unknownPosting:
            return "That job is not in JobFit any more, so no reminder was set."
        }
    }
}
