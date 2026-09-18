import Foundation

/// What a reminder will say and when it will fire (brief 13).
public struct ReminderPlan: Sendable {
    public let title: String
    public let due: Date
    public let notes: String
    /// The deadline the plan was derived from, or nil when the user chose the date themselves.
    /// Carried so the confirmation screen can show which of the two this is.
    public let deadline: Date?

    public init(title: String, due: Date, notes: String, deadline: Date?) {
        self.title = title
        self.due = due
        self.notes = notes
        self.deadline = deadline
    }
}

/// Decides when to remind, and refuses when it cannot know (brief 0.1, 13).
///
/// Deliberately has no fallback. Every branch that cannot produce an honest date throws instead
/// of picking one, because a reminder fires days later, in another app, when the posting is long
/// out of sight: a guessed date does not read as a guess, it reads as a deadline.
public enum ReminderPlanner {
    public enum Lead: String, Sendable, CaseIterable {
        case threeDays
        case oneDay
        /// A date the user typed. Theirs, not the model's, so it needs no deadline in the posting.
        case manual

        public var label: String {
            switch self {
            case .threeDays: "3 days before the deadline"
            case .oneDay: "1 day before the deadline"
            case .manual: "A date I choose"
            }
        }
    }

    public enum PlanError: Error, LocalizedError, Equatable {
        case noDeadline(Lead)
        case noManualDate
        case unparsableDeadline(String)
        case alreadyPassed(Date)

        public var errorDescription: String? {
            switch self {
            case .noDeadline:
                return "This posting does not state a closing date, so there is nothing to count back from. Choose a date yourself instead."
            case .noManualDate:
                return "Pick the date you want to be reminded on."
            case .unparsableDeadline(let raw):
                return "The closing date reads as \"\(raw)\", which is not a date this app can work from. Choose a date yourself instead."
            case .alreadyPassed(let date):
                return "That reminder would fall on \(Self.format(date)), which has already passed. Nothing was scheduled: moving it to a date you did not choose would be inventing one."
            }
        }

        private static func format(_ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            return formatter.string(from: date)
        }
    }

    /// Reminders fire at 09:00. Due at midnight, a reminder for the 17th arrives on the evening
    /// of the 16th and reads as a day earlier than it is.
    static let hourOfDay = 9

    public static func plan(
        title: String,
        company: String,
        deadline: String?,
        applyURL: String?,
        lead: Lead,
        manualDate: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> ReminderPlan {
        let deadlineDate = try parsedDeadline(deadline, lead: lead, calendar: calendar)
        let due: Date

        switch lead {
        case .manual:
            guard let manualDate else { throw PlanError.noManualDate }
            due = try atNine(manualDate, calendar: calendar)
        case .threeDays, .oneDay:
            guard let deadlineDate else { throw PlanError.noDeadline(lead) }
            let days = lead == .threeDays ? -3 : -1
            guard let shifted = calendar.date(byAdding: .day, value: days, to: deadlineDate) else {
                throw PlanError.noDeadline(lead)
            }
            due = try atNine(shifted, calendar: calendar)
        }

        guard due > now else { throw PlanError.alreadyPassed(due) }

        let name = company.isEmpty ? title : "\(title) at \(company)"
        return ReminderPlan(
            title: "Apply: \(name)",
            due: due,
            notes: notes(deadline: deadlineDate, applyURL: applyURL, calendar: calendar),
            deadline: deadlineDate)
    }

    /// A parse failure is reported, never treated as "no deadline". The two lead to different
    /// advice, and one of them means the app read something it did not understand.
    private static func parsedDeadline(
        _ deadline: String?, lead: Lead, calendar: Calendar
    ) throws -> Date? {
        guard let deadline, !deadline.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withFullDate]
        parser.timeZone = calendar.timeZone
        guard let parsed = parser.date(from: deadline) else {
            // Only an obstacle when the lead depends on it. A manual reminder does not care that
            // the posting's own wording was unreadable.
            if lead == .manual { return nil }
            throw PlanError.unparsableDeadline(deadline)
        }
        return parsed
    }

    private static func atNine(_ date: Date, calendar: Calendar) throws -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = hourOfDay
        guard let result = calendar.date(from: parts) else { throw PlanError.noManualDate }
        return result
    }

    /// The reminder fires in another app, days later, with none of this context on screen.
    private static func notes(deadline: Date?, applyURL: String?, calendar: Calendar) -> String {
        var lines: [String] = []
        if let deadline {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withFullDate]
            formatter.timeZone = calendar.timeZone
            lines.append("Applications close \(formatter.string(from: deadline)).")
        } else {
            lines.append("The posting states no closing date. This is the date you chose.")
        }
        if let applyURL, !applyURL.isEmpty { lines.append(applyURL) }
        lines.append("Scheduled by Jobell.")
        return lines.joined(separator: "\n")
    }
}
