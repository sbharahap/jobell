import Foundation

/// Where a suggestion attaches in the resume, so the margin annotation can sit beside its line
/// rather than floating in a list of loose cards (brief 16.1).
public struct AnchorRange: Codable, Sendable, Equatable {
    /// Character offset into the resume's plain text.
    public let location: Int
    public let length: Int
    /// Which template slot this text came from, kept so export can put the final wording back
    /// without the model rebuilding any LaTeX (brief 16.3).
    public let slotID: String?

    public init(location: Int, length: Int, slotID: String? = nil) {
        self.location = location
        self.length = length
        self.slotID = slotID
    }
}

public enum SuggestionStatus: String, Codable, Sendable, CaseIterable {
    /// Not reviewed. Export stays locked while any of these remain (brief 16.2).
    case pending
    /// The suggestion is taken as written. `finalText` is `proposedText`.
    case accepted
    /// The original line stands. `finalText` is `originalText`.
    case rejected
    /// The user wrote `finalText` themselves. Never blocked by the evidence validator, since
    /// it is their resume and their claim to make, but always marked differently in the UI so
    /// they can see what the system checked and what it did not (brief 16.2).
    case editedManual
}

/// One proposed rewrite of one line of the resume (brief 3, 16).
///
/// The user's resume file is never modified. A change exists only here until they accept or
/// edit it, and the finished document is assembled at export (brief 3).
public struct Suggestion: Codable, Sendable, Identifiable {
    public let id: String
    public let anchorRange: AnchorRange
    /// The line exactly as the resume has it today.
    public let originalText: String
    /// What the model proposes instead. Never shown as the truth: it is a proposal until
    /// a human acts on it.
    public let proposedText: String
    /// What will actually be exported. Follows from `status`.
    public var finalText: String
    /// Why this change is being suggested, in one sentence, shown beside the evidence.
    public let reason: String
    /// Chunks from the user's own documents that support every claim in `proposedText`.
    /// A suggestion that cannot cite them does not survive the validator (brief 0.2).
    public let evidenceIds: [String]
    public var status: SuggestionStatus
    /// Set when the validator rejected or weakened the model's proposal.
    public let rejectionReason: String?
    /// True when the evidence for this line comes from a sentence in the collective voice
    /// ("we built", "our team"), which does not say who did the work.
    ///
    /// Measured, not hypothetical: the portfolio says "we utilize Rust" and the Rust was a
    /// teammate's. No model can recover that from the text, so it is surfaced for confirmation
    /// rather than hidden behind a confidence score.
    public let collectiveVoiceEvidence: Bool

    public init(
        id: String,
        anchorRange: AnchorRange,
        originalText: String,
        proposedText: String,
        finalText: String? = nil,
        reason: String,
        evidenceIds: [String],
        status: SuggestionStatus = .pending,
        rejectionReason: String? = nil,
        collectiveVoiceEvidence: Bool = false
    ) {
        self.id = id
        self.anchorRange = anchorRange
        self.originalText = originalText
        self.proposedText = proposedText
        self.finalText = finalText ?? originalText
        self.reason = reason
        self.evidenceIds = evidenceIds
        self.status = status
        self.rejectionReason = rejectionReason
        self.collectiveVoiceEvidence = collectiveVoiceEvidence
    }

    /// Applying a decision is the only way `finalText` changes, so it can never drift from
    /// what the user chose.
    public mutating func apply(_ decision: SuggestionStatus, manualText: String? = nil) {
        status = decision
        switch decision {
        case .pending: finalText = originalText
        case .accepted: finalText = proposedText
        case .rejected: finalText = originalText
        case .editedManual: finalText = manualText ?? finalText
        }
    }
}

/// A set of suggestions for one posting, and the rule that gates export.
public struct TailoringSession: Codable, Sendable {
    public var suggestions: [Suggestion]

    public init(suggestions: [Suggestion]) {
        self.suggestions = suggestions
    }

    public var pendingCount: Int { suggestions.filter { $0.status == .pending }.count }
    public var reviewedCount: Int { suggestions.count - pendingCount }

    /// Brief 16.2 and 16.3: nothing is exported while a suggestion is still unreviewed.
    public var canExport: Bool { pendingCount == 0 }

    /// Lines the user wrote themselves, which the validator deliberately does not check.
    public var manuallyEdited: [Suggestion] {
        suggestions.filter { $0.status == .editedManual }
    }
}
