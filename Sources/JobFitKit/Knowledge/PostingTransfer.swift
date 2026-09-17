import Foundation
import SwiftData
import UniformTypeIdentifiers

extension UTType {
    /// A `.jobfit` file: one posting with its analysis, sent from the iPhone to the Mac by AirDrop.
    /// Declared in both apps' Info.plist, which is what lets the Mac open it with JobFit.
    public static let jobfitPosting = UTType(exportedAs: "com.sbharahap.jobfit.posting", conformingTo: .json)
}

/// One saved posting as a file, for AirDrop (decided 2026-09-17).
///
/// The other way across when iCloud cannot be used: the user's iCloud storage was full, and
/// CloudKit refused every upload. AirDrop goes device to device with no server and no quota.
/// Only the posting crosses - its text, the analysis and where the user is with it. None of the
/// user's documents are in the file; the Mac has its own.
public struct PostingTransfer: Codable, Sendable {
    /// Bumped when the shape changes, so an older app can refuse a file it would misread.
    public static let currentFormat = 1

    public var format: Int
    public var postingText: String
    public var kind: String
    public var extraction: JobExtraction
    public var refusedStages: [String]
    public var isTracked: Bool
    public var appliedAt: Date?
    public var reminderID: String?
    public var capturedAt: Date
    public var capturedOn: String

    public enum TransferError: Error, LocalizedError {
        case notFound
        case unreadable
        case newerFormat

        public var errorDescription: String? {
            switch self {
            case .notFound: "This posting has no saved analysis to send. Analyse it again first."
            case .unreadable: "This file is not a JobFit posting, or it was damaged on the way."
            case .newerFormat: "This posting was sent from a newer JobFit. Update JobFit on this device, then open it again."
            }
        }
    }

    /// Reads one posting out of the store, every copy of it merged, as a file's contents.
    public static func make(id: String, at url: URL) throws -> PostingTransfer {
        guard let capture = try PostingStore.capture(id: id, at: url),
              let snapshot = try PostingStore.snapshot(id: id, at: url)
        else { throw TransferError.notFound }
        return PostingTransfer(
            format: currentFormat, postingText: capture.postingText, kind: capture.kind,
            extraction: capture.extraction, refusedStages: capture.refusedStages,
            isTracked: snapshot.isTracked, appliedAt: snapshot.appliedAt,
            reminderID: snapshot.reminderID, capturedAt: snapshot.capturedAt,
            capturedOn: snapshot.capturedOn)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> PostingTransfer {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // The format is read on its own first, so a newer file is named as newer rather than
        // reported as damaged.
        struct Header: Decodable { let format: Int }
        guard let header = try? decoder.decode(Header.self, from: data) else { throw TransferError.unreadable }
        guard header.format <= currentFormat else { throw TransferError.newerFormat }
        guard let transfer = try? decoder.decode(PostingTransfer.self, from: data) else { throw TransferError.unreadable }
        return transfer
    }

    /// "Gojek - AI Engineer.jobfit", with the characters a file name cannot hold taken out.
    public var fileName: String {
        let parts = [extraction.company, extraction.title].compactMap { $0 }.filter { !$0.isEmpty }
        let name = (parts.isEmpty ? "Job posting" : parts.joined(separator: " - "))
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")).joined()
            .trimmingCharacters(in: .whitespaces)
        return String(name.prefix(80)) + ".jobfit"
    }

    /// Adds the posting to this device's store, or brings the stored one up to date.
    ///
    /// Progress only ever moves forward: tracked stays tracked, and an applied date already
    /// recorded here is kept. Sending the same file twice changes nothing the second time.
    /// Returns the posting's id.
    @discardableResult
    public func save(at url: URL) throws -> String {
        let record = PostingCapture.record(
            from: extraction, source: postingText, sourceKind: kind, refusedStages: refusedStages)
        record.capturedAt = capturedAt
        record.capturedOn = capturedOn
        record.isTracked = isTracked
        try PostingStore.save(record, at: url)

        let id = record.id
        let context = ModelContext(try SharedContainer.container(at: url))
        for copy in try context.fetch(FetchDescriptor<StoredJobPosting>(predicate: #Predicate { $0.id == id })) {
            if copy.appliedAt == nil { copy.appliedAt = appliedAt }
            if copy.reminderID == nil { copy.reminderID = reminderID }
        }
        try context.save()
        return id
    }
}
