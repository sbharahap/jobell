import EventKit
import Foundation

/// Writes a planned reminder into the user's own Reminders (brief 13).
///
/// Split from `ReminderPlanner` so the date rules can be tested without EventKit and without a
/// permission prompt. This half does nothing but ask, write, and report what happened.
public struct ReminderService: Sendable {
    public enum ServiceError: Error, LocalizedError {
        case denied
        case restricted
        case noWritableList
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .denied:
                return "JobFit does not have permission to add reminders. Nothing was scheduled. You can grant it in System Settings > Privacy & Security > Reminders."
            case .restricted:
                return "This Mac does not allow apps to add reminders, so nothing was scheduled."
            case .noWritableList:
                return "No Reminders list on this Mac can be written to, so nothing was scheduled."
            case .writeFailed(let reason):
                return "The reminder could not be saved: \(reason)"
            }
        }
    }

    public init() {}

    public static var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .reminder)
    }

    /// Asks only when the answer is not already known.
    ///
    /// Calling this on every attempt would show nothing the second time and hide a denial behind
    /// a silent no-op, so a refusal is turned into an error the caller can put on screen.
    public static func requestAccess() async throws {
        switch authorizationStatus {
        case .fullAccess:
            return
        case .denied, .writeOnly:
            // writeOnly is a calendar-only grant; reminders need full access.
            throw ServiceError.denied
        case .restricted:
            throw ServiceError.restricted
        default:
            let granted = try await EKEventStore().requestFullAccessToReminders()
            if !granted { throw ServiceError.denied }
        }
    }

    /// Writes the reminder and returns its identifier.
    ///
    /// The identifier is stored against the posting so a second press updates the same reminder
    /// rather than leaving the user with a pile of duplicates for one job.
    @discardableResult
    public func schedule(_ plan: ReminderPlan, replacing existingID: String? = nil) async throws -> String {
        try await Self.requestAccess()
        let store = EKEventStore()

        let reminder: EKReminder
        if let existingID, let found = store.calendarItem(withIdentifier: existingID) as? EKReminder {
            reminder = found
        } else {
            reminder = EKReminder(eventStore: store)
            guard let list = store.defaultCalendarForNewReminders() else {
                throw ServiceError.noWritableList
            }
            reminder.calendar = list
        }

        reminder.title = plan.title
        reminder.notes = plan.notes
        // Both, deliberately: a due date alone puts the reminder in a list without ever
        // interrupting anyone, which is not what "remind me" means.
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: plan.due)
        reminder.dueDateComponents = parts
        reminder.addAlarm(EKAlarm(absoluteDate: plan.due))

        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ServiceError.writeFailed(error.localizedDescription)
        }
        return reminder.calendarItemIdentifier
    }

    public func cancel(_ identifier: String) throws {
        let store = EKEventStore()
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            return
        }
        try store.remove(reminder, commit: true)
    }
}
