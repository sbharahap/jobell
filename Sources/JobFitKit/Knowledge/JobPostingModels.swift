import Foundation
import SwiftData

/// A posting the user has captured and analysed (brief 3).
///
/// `appliedAt` is what drives the widget: nil means not applied yet, and that is the list the
/// home screen shows and the button clears (brief 17).
@Model
public final class StoredJobPosting {
    // No unique constraint and a default for every value: CloudKit requires both (brief 18).
    public var id: String = ""
    public var source: String = ""
    public var capturedAt: Date = Date()

    public var title: String = ""
    public var company: String = ""
    /// ISO-8601, and often nil: most remote postings roll. Never invented (brief 13).
    public var applyDeadline: String?
    public var applyURL: String?

    /// Raw values rather than the enums, so the widget can read this store without linking the
    /// whole library.
    public var eligibilityOutcome: String = ""
    public var tier: String?

    /// Identifier of the reminder created for this posting, when the user asked for one.
    ///
    /// Stored so a second request updates that reminder rather than leaving a pile of duplicates
    /// for one job, and so it can be cancelled (brief 13).
    public var reminderID: String?

    /// nil means not applied. Set by `MarkAsAppliedIntent` from the widget, without the app
    /// being opened (brief 17).
    public var appliedAt: Date?

    /// Whether the user pressed Track. Every analysed posting is kept, so one read on the iPhone
    /// can be opened on the Mac, but only a tracked one reaches the widget and its reminders.
    /// True by default because every row written before this field existed was tracked.
    public var isTracked: Bool = true

    /// The posting's own text and the analysis of it, so opening it later, on either device,
    /// shows the same result without reading it again.
    public var postingText: String = ""
    public var analysis: Data?

    /// "iPhone" or "Mac": where the posting was captured, so a synced list says which it came from.
    public var capturedOn: String = ""

    public init(
        id: String,
        source: String,
        capturedAt: Date = Date(),
        title: String,
        company: String,
        applyDeadline: String? = nil,
        applyURL: String? = nil,
        eligibilityOutcome: String,
        tier: String? = nil,
        appliedAt: Date? = nil,
        reminderID: String? = nil,
        isTracked: Bool = true,
        postingText: String = "",
        analysis: Data? = nil,
        capturedOn: String = ""
    ) {
        self.id = id
        self.source = source
        self.capturedAt = capturedAt
        self.title = title
        self.company = company
        self.applyDeadline = applyDeadline
        self.applyURL = applyURL
        self.eligibilityOutcome = eligibilityOutcome
        self.tier = tier
        self.appliedAt = appliedAt
        self.reminderID = reminderID
        self.isTracked = isTracked
        self.postingText = postingText
        self.analysis = analysis
        self.capturedOn = capturedOn
    }

    /// The deadline as a date, or nil when the posting states none.
    ///
    /// Parsed rather than stored as a Date so the absence stays visible: a posting with no
    /// deadline has none, and the widget says so instead of showing a date nobody wrote
    /// (brief 13).
    public var deadlineDate: Date? {
        guard let applyDeadline else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withFullDate]
        return parser.date(from: applyDeadline)
    }

    public var isApplied: Bool { appliedAt != nil }
}
