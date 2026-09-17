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
                #if os(macOS)
                return "JobFit does not have permission to add reminders. Nothing was scheduled. You can grant it in System Settings > Privacy & Security > Reminders."
                #else
                return "JobFit does not have permission to add reminders. Nothing was scheduled. You can grant it in Settings > Apps > JobFit > Reminders."
                #endif
            case .restricted:
                return "This device does not allow apps to add reminders, so nothing was scheduled."
            case .noWritableList:
                // Said on the iPhone too, where "this Mac" made no sense.
                return "Your Reminders app has no list JobFit can add to, so nothing was scheduled. Open Reminders, make sure it has a list, then try again."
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
    public static func requestAccess(using store: EKEventStore = EKEventStore()) async throws {
        switch authorizationStatus {
        case .fullAccess:
            return
        case .denied, .writeOnly:
            // writeOnly is a calendar-only grant; reminders need full access.
            throw ServiceError.denied
        case .restricted:
            throw ServiceError.restricted
        default:
            let granted = try await store.requestFullAccessToReminders()
            if !granted { throw ServiceError.denied }
        }
    }

    /// Writes the reminder and returns its identifier.
    ///
    /// The identifier is stored against the posting so a second press updates the same reminder
    /// rather than leaving the user with a pile of duplicates for one job.
    @discardableResult
    public func schedule(_ plan: ReminderPlan, replacing existingID: String? = nil) async throws -> String {
        // One store for the request and the write. A store made before access was granted, or
        // one that has not loaded its sources yet, reports no lists at all: that is how the
        // iPhone said there was nowhere to write on its first reminder.
        let store = EKEventStore()
        try await Self.requestAccess(using: store)
        store.refreshSourcesIfNecessary()

        let reminder: EKReminder
        if let existingID, let found = Self.find(existingID, in: store) {
            reminder = found
        } else {
            reminder = EKReminder(eventStore: store)
            // The default list first; with no default set, any list that accepts new items.
            guard let list = store.defaultCalendarForNewReminders()
                    ?? store.calendars(for: .reminder).first(where: \.allowsContentModifications) else {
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
        // Replaced, not added to. Rescheduling used to append a second alarm to the first, so one
        // reminder rang once per time it had been set.
        reminder.alarms = [EKAlarm(absoluteDate: plan.due)]

        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ServiceError.writeFailed(error.localizedDescription)
        }
        // The external identifier, which names the same reminder on every device signed in to the
        // account. calendarItemIdentifier is local: a reminder set on the iPhone could not be
        // found from the Mac, which would then have added a duplicate once the store synced.
        return reminder.calendarItemExternalIdentifier ?? reminder.calendarItemIdentifier
    }

    /// Looks a stored identifier up either way: postings tracked before sync hold the local form.
    static func find(_ identifier: String, in store: EKEventStore) -> EKReminder? {
        if let shared = store.calendarItems(withExternalIdentifier: identifier).compactMap({ $0 as? EKReminder }).first {
            return shared
        }
        return store.calendarItem(withIdentifier: identifier) as? EKReminder
    }

    public func cancel(_ identifier: String) throws {
        let store = EKEventStore()
        guard let reminder = Self.find(identifier, in: store) else { return }
        try store.remove(reminder, commit: true)
    }
}
