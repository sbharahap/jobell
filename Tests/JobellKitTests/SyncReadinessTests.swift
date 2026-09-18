import CloudKit
import Foundation
import SwiftData
import Testing
@testable import JobellKit

/// What changes when two devices can write the same records (brief 18).
///
/// CloudKit does not support unique constraints, so the store can no longer refuse a second row
/// with an id it already holds. Two devices will produce exactly that: the same resume indexed
/// on the iPhone and the Mac gets the same document and chunk ids, and the same posting captured
/// on both gets the same fingerprint. Every read has to treat those as one record.
@Suite("Duplicates from sync", .serialized)
@MainActor
struct SyncReadinessTests {
    func freshStore() throws -> KnowledgeStore {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sync-\(UUID().uuidString).store")
        return try KnowledgeStore(url: url)
    }

    func posting(_ id: String, applied: Date? = nil, reminder: String? = nil, captured: Date = Date()) -> StoredJobPosting {
        StoredJobPosting(id: id, source: "paste", capturedAt: captured, title: "AI Engineer", company: "Gojek",
                         applyDeadline: "2026-10-01", eligibilityOutcome: "pass", appliedAt: applied, reminderID: reminder)
    }

    @Test("the store accepts two rows with one id, as a synced store will")
    func duplicatesCanExist() throws {
        let store = try freshStore()
        store.context.insert(posting("p1"))
        store.context.insert(posting("p1"))
        try store.context.save()
        #expect(try store.context.fetch(FetchDescriptor<StoredJobPosting>()).count == 2)
    }

    @Test("a posting present twice is listed once")
    func duplicatePostingListedOnce() throws {
        let store = try freshStore()
        store.context.insert(posting("p1"))
        store.context.insert(posting("p1"))
        try store.context.save()
        let url = store.container.configurations.first!.url
        #expect(try PostingStore.unapplied(at: url, limit: 10).count == 1)
    }

    /// The failure that matters: applied on the iPhone, still unapplied in the Mac's copy. The
    /// widget must not bring back work the user has done.
    @Test("if any copy is applied, the posting is applied")
    func appliedWins() throws {
        let store = try freshStore()
        store.context.insert(posting("p1"))
        store.context.insert(posting("p1", applied: Date()))
        try store.context.save()
        let url = store.container.configurations.first!.url
        #expect(try PostingStore.unapplied(at: url, limit: 10).isEmpty)
    }

    @Test("a reminder set on either copy is kept")
    func reminderIsKept() throws {
        let store = try freshStore()
        store.context.insert(posting("p1"))
        store.context.insert(posting("p1", reminder: "EXT-1"))
        try store.context.save()
        let url = store.container.configurations.first!.url
        #expect(try PostingStore.snapshot(id: "p1", at: url)?.reminderID == "EXT-1")
    }

    /// The same resume indexed on both devices must not double every piece of evidence.
    @Test("a chunk present twice is one retrieval candidate")
    func duplicateChunkIsOneCandidate() throws {
        let store = try freshStore()
        for _ in 0..<2 {
            let document = StoredDocument(id: "resume", kind: .resume, filename: "resume.pdf", addedAt: Date(), rawText: "x")
            store.context.insert(document)
            let chunk = StoredChunk(id: "resume#0", text: "Built a YOLO detector", sectionLabel: "", order: 0, embedding: [0.1, 0.2])
            chunk.document = document
            store.context.insert(chunk)
        }
        try store.context.save()
        #expect(try store.candidates().count == 1)
        #expect(try store.documents().count == 1)
    }

    /// Tracked on one device, only read on the other: still tracked.
    @Test("if any copy is tracked, the posting is tracked")
    func trackedWins() throws {
        let store = try freshStore()
        let untracked = posting("p1")
        untracked.isTracked = false
        store.context.insert(untracked)
        store.context.insert(posting("p1"))
        try store.context.save()
        let url = store.container.configurations.first!.url
        #expect(try PostingStore.unapplied(at: url, limit: 10).count == 1)
    }

    /// Merging deletes the extra rows for good, keeping what either copy knew.
    @Test("merging keeps one row per id and carries over applied and reminder")
    func mergeKeepsTheBest() throws {
        let store = try freshStore()
        store.context.insert(posting("p1", reminder: "EXT-1", captured: Date(timeIntervalSince1970: 1)))
        store.context.insert(posting("p1", applied: Date(), captured: Date(timeIntervalSince1970: 2)))
        let firstDoc = StoredDocument(id: "resume", kind: .resume, filename: "resume.pdf", addedAt: Date(timeIntervalSince1970: 1), rawText: "x")
        let secondDoc = StoredDocument(id: "resume", kind: .resume, filename: "resume.pdf", addedAt: Date(timeIntervalSince1970: 2), rawText: "x")
        store.context.insert(firstDoc); store.context.insert(secondDoc)
        try store.context.save()

        let removed = try store.mergeDuplicates()
        #expect(removed == 2)
        let postings = try store.context.fetch(FetchDescriptor<StoredJobPosting>())
        #expect(postings.count == 1)
        #expect(postings.first?.appliedAt != nil)
        #expect(postings.first?.reminderID == "EXT-1")
        #expect(try store.context.fetch(FetchDescriptor<StoredDocument>()).count == 1)
    }
}

/// Sync is the user's to turn on, and only the app itself syncs (brief 18).
@Suite("Sync setting")
struct SyncSettingTests {
    @Test("sync is off unless the user turned it on")
    func offByDefault() {
        let defaults = UserDefaults(suiteName: "sync-test-\(UUID().uuidString)")!
        #expect(!SyncSetting.isRequested(in: defaults))
    }

    /// The shape the mirror really reported with a full iCloud account: partial failure on top,
    /// quota exceeded on each record.
    @Test("a full iCloud account is named, not reported as error 2")
    func quotaIsNamed() {
        let record = NSError(domain: CKErrorDomain, code: CKError.Code.quotaExceeded.rawValue)
        let partial = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue,
                              userInfo: [CKPartialErrorsByItemIDKey: ["record-1": record]])
        #expect(SyncMonitor.describe(partial)?.contains("iCloud storage is full") == true)
    }

    @Test("a dropped connection is not reported")
    func networkIsQuiet() {
        #expect(SyncMonitor.describe(NSError(domain: CKErrorDomain, code: CKError.Code.networkUnavailable.rawValue)) == nil)
    }

    /// A widget or the command line opening the store must never start a second mirror of it.
    @Test("only the main app process syncs, whatever the setting")
    func onlyTheAppSyncs() {
        #expect(!SyncSetting.processMaySync(bundleIdentifier: "com.sbharahap.Jobell.Widget"))
        #expect(!SyncSetting.processMaySync(bundleIdentifier: nil))
        #expect(SyncSetting.processMaySync(bundleIdentifier: "com.sbharahap.Jobell"))
    }
}

/// What the rename to Jobell must not lose (2026-09-18).
@Suite("Rename migration")
struct RenameMigrationTests {
    @Test("the store written as JobFit is still looked for")
    func legacyPathsIncludeJobFit() {
        let paths = KnowledgeStore.legacyURLs().map(\.path)
        #expect(paths.contains { $0.contains("JobFit") })
    }

    @Test("the sync setting is carried over, and never overwrites an answer already given")
    func settingCarriesOver() {
        let previous = UserDefaults(suiteName: KnowledgeStore.previousAppGroupIdentifier)!
        previous.set(true, forKey: SyncSetting.key)
        defer { previous.removeObject(forKey: SyncSetting.key) }

        let fresh = UserDefaults(suiteName: "rename-\(UUID().uuidString)")!
        SyncSetting.importLegacySettingIfUnset(in: fresh)
        #expect(SyncSetting.isRequested(in: fresh))

        let answered = UserDefaults(suiteName: "rename-\(UUID().uuidString)")!
        SyncSetting.setRequested(false, in: answered)
        SyncSetting.importLegacySettingIfUnset(in: answered)
        #expect(!SyncSetting.isRequested(in: answered))
    }
}
