import AppIntents
import Foundation

/// The App Intent that satisfies the challenge, and does so by being useful (brief 17).
///
/// Lives in the shared framework rather than in the widget, so both the app and the widget vend
/// it. With the intent defined only in the extension, its metadata existed in that bundle alone
/// and the system would not resolve it: the button rendered and did nothing when pressed.
///
/// It is deliberately not a Siri question-and-answer flow. An App Intent only earns its keep
/// when something outside the app triggers it: a button inside the app needs no intent at all,
/// just a function call. This runs from a button on a widget, on the home screen, without the
/// app being opened.
public struct MarkAsAppliedIntent: AppIntent {
    public static let title: LocalizedStringResource = "Mark as applied"
    public static let description = IntentDescription(
        "Records that you have applied to a job, so it stops appearing in the not-applied list."
    )
    /// Nothing to show and nothing to confirm: the user pressed a button next to the job they
    /// meant. Opening the app would defeat the point.
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Job")
    public var postingID: String

    public init() {}

    public init(postingID: String) {
        self.postingID = postingID
    }

    public func perform() async throws -> some IntentResult {
        try PostingStore.markApplied(id: postingID, at: KnowledgeStore.defaultURL())
        return .result()
    }
}
