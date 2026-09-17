import CloudKit
import CoreData
import Foundation
import OSLog

/// Watches the store's iCloud mirror and keeps the last problem where every screen can read it.
///
/// Sync failures happen out of sight. The first real test had both devices set to sync while the
/// iCloud account had no storage left: every upload was refused with "Quota Exceeded", nothing
/// reached the other device, and the only place that said so was the system log.
public enum SyncMonitor {
    static let problemKey = "iCloudSyncProblem"
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    /// Called once at launch, before the store opens, so the first events are not missed.
    public static func start() {
        guard observer == nil, SyncSetting.isActiveForThisProcess else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: nil
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil
            else { return }
            if let error = event.error, !event.succeeded {
                Logger(subsystem: "com.sbharahap.JobFit", category: "sync")
                    .error("sync: event \(event.type.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                if let problem = describe(error) { setProblem(problem) }
            } else if event.succeeded, event.type == .export {
                // Only an upload that went through shows the problem is gone; a download can
                // succeed while uploads are still being refused.
                setProblem(nil)
            }
        }
    }

    public static func problem(in defaults: UserDefaults = SyncSetting.sharedDefaults) -> String? {
        defaults.string(forKey: problemKey)
    }

    static func setProblem(_ problem: String?, in defaults: UserDefaults = SyncSetting.sharedDefaults) {
        defaults.set(problem, forKey: problemKey)
    }

    /// Plain words for the failures a person can act on. A dropped connection is not stored: it
    /// clears itself, and saying so would only alarm.
    static func describe(_ error: Error) -> String? {
        let codes = cloudKitCodes(in: error as NSError)
        if codes.contains(.quotaExceeded) {
            return "Your iCloud storage is full, so nothing from JobFit can sync. Free up space in iCloud, then reopen JobFit on both devices."
        }
        // What the mirror actually hands over: "partial failure" with the per-record reasons
        // stripped, so a full account cannot be told apart from other refusals here. Measured on
        // 2026-09-17, when the log said "Quota exceeded" and the event said only error 2. The
        // likeliest cause is named, as a cause to check rather than a fact.
        if codes == [.partialFailure] {
            return "iCloud refused to store JobFit's data, so nothing is syncing. The usual reason is that iCloud storage is full: check it in Settings under your name, then iCloud. Once there is space, reopen JobFit on both devices."
        }
        if codes.contains(.notAuthenticated) {
            return "This device is not signed in to iCloud, so nothing can sync."
        }
        if codes.contains(where: { [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy].contains($0) }) {
            return nil
        }
        return "iCloud sync failed: \(error.localizedDescription)"
    }

    /// Every CloudKit code in an error, its per-record errors and what it wraps. The reason sits
    /// a level down: the event carries "partial failure", and "quota exceeded" is on each record.
    /// Read from userInfo directly, since the typed accessor found nothing in the errors the
    /// mirror really reported.
    static func cloudKitCodes(in error: NSError) -> [CKError.Code] {
        var codes: [CKError.Code] = []
        if error.domain == CKErrorDomain, let code = CKError.Code(rawValue: error.code) {
            codes.append(code)
        }
        if let partial = error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Any] {
            for case let inner as NSError in partial.values { codes += cloudKitCodes(in: inner) }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            codes += cloudKitCodes(in: underlying)
        }
        return codes
    }
}
