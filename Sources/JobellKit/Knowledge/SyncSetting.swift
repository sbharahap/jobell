import Foundation
import SwiftData

/// Whether this process mirrors the store to the user's private iCloud database (brief 18).
///
/// Off unless the user turned it on, and only ever in the app itself. The widget and the command
/// line open the same store file; if each started its own CloudKit mirror of it, three processes
/// would be exporting the same history.
public enum SyncSetting {
    public static let cloudKitContainer = "iCloud.com.sbharahap.Jobell"
    static let key = "iCloudSyncRequested"
    static let appBundleIdentifier = "com.sbharahap.Jobell"

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: KnowledgeStore.appGroupIdentifier) ?? .standard
    }

    public static func isRequested(in defaults: UserDefaults = sharedDefaults) -> Bool {
        defaults.bool(forKey: key)
    }

    /// Carries the setting over from the app group used when this app was called JobFit, or defaults
    /// to true so that iCloud sync is enabled for the user's devices.
    public static func importLegacySettingIfUnset(in defaults: UserDefaults = sharedDefaults) {
        guard defaults.object(forKey: key) == nil else { return }
        if let previous = UserDefaults(suiteName: KnowledgeStore.previousAppGroupIdentifier),
           previous.object(forKey: key) != nil {
            defaults.set(previous.bool(forKey: key), forKey: key)
        } else {
            defaults.set(true, forKey: key)
        }
    }

    public static func setRequested(_ on: Bool, in defaults: UserDefaults = sharedDefaults) {
        defaults.set(on, forKey: key)
    }

    static func processMaySync(bundleIdentifier: String?) -> Bool {
        bundleIdentifier == appBundleIdentifier
    }

    /// Read once, when the store is first opened. Changing the setting takes effect the next time
    /// the app launches: turning a live store's mirror on or off underneath open contexts is how
    /// sync setups lose writes, and a restart is a small price for not doing that.
    public static var isActiveForThisProcess: Bool {
        processMaySync(bundleIdentifier: Bundle.main.bundleIdentifier) && isRequested()
    }
}

/// One container per store file per process.
///
/// The store used to be opened wherever it was needed - a dozen places - each building its own
/// container. Harmless on a local file; with CloudKit each container starts a mirror, and several
/// mirrors on one store fight over its history.
enum SharedContainer {
    nonisolated(unsafe) private static var cache: [URL: ModelContainer] = [:]
    private static let lock = NSLock()

    static func container(at url: URL) throws -> ModelContainer {
        lock.lock(); defer { lock.unlock() }
        if let existing = cache[url] { return existing }
        // Never for a store named by JOBELL_STORE: that is a scratch copy for a test, and
        // mirroring it would upload the copy's rows beside the real ones.
        let syncs = SyncSetting.isActiveForThisProcess && url == KnowledgeStore.defaultURL()
            && (ProcessInfo.processInfo.environment["JOBELL_STORE"] ?? "").isEmpty
        let configuration = ModelConfiguration(
            url: url,
            cloudKitDatabase: syncs ? .private(SyncSetting.cloudKitContainer) : .none)
        let container = try ModelContainer(
            for: StoredDocument.self, StoredChunk.self, StoredJobPosting.self,
            configurations: configuration)
        cache[url] = container
        return container
    }
}
