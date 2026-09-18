import Foundation
import FoundationModels

/// Reads a posting too long for one call in overlapping parts, and combines what they return.
///
/// Measured: a pasted posting of 9,891 characters needed 5,046 tokens for its first stage against
/// a 4,096-token window, and was refused outright; set A's LOKER 15 and 38 failed the same way.
/// Refusal was the original choice over cutting, because work-authorisation wording often sits in
/// the closing lines. Reading every part keeps that reason and removes the refusal.
enum PostingWindows {
    /// Lines each later part repeats from before its start, so a "Requirements:" heading is
    /// not separated from the bullets under it.
    static let overlapLines = 3
    /// Halving three times allows eight parts, roughly 40,000 characters, before refusing.
    static let maxDepth = 3

    /// Runs `work` over the whole text, and over halves of it whenever it overflows.
    static func run<T>(
        _ text: String, depth: Int = 0, _ work: (String) async throws -> T
    ) async throws -> [T] {
        do {
            return [try await work(text)]
        } catch where isOverflow(error) && depth < maxDepth {
            guard let (first, second) = halves(text) else { throw error }
            return try await run(first, depth: depth + 1, work)
                + run(second, depth: depth + 1, work)
        }
    }

    static func isOverflow(_ error: Error) -> Bool {
        if case ExtractionError.tooLongForContext = error { return true }
        if let generation = error as? LanguageModelSession.GenerationError,
           case .exceededContextWindowSize = generation { return true }
        return false
    }

    /// Splits at the line boundary nearest the middle, the second part beginning a few lines
    /// early. Nil for text that is a single line, which cannot be split without cutting a
    /// sentence - the silent loss this exists to avoid.
    static func halves(_ text: String) -> (String, String)? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return nil }
        var total = 0
        var middle = lines.count / 2
        let half = text.count / 2
        for (index, line) in lines.enumerated() {
            total += line.count + 1
            if total >= half { middle = max(1, min(lines.count - 1, index + 1)); break }
        }
        let first = lines[..<middle].joined(separator: "\n")
        let secondStart = max(1, middle - overlapLines)
        let second = lines[secondStart...].joined(separator: "\n")
        // Overlap must not reproduce the whole text, or a two-line posting would recurse forever.
        guard second.count < text.count else {
            return (first, lines[middle...].joined(separator: "\n"))
        }
        return (first, second)
    }

    // MARK: - Combining parts

    /// The first stated value of each field, in reading order: a title and a company are
    /// stated at the top, and a later part naming "something else" is more often a similar-role
    /// link than a correction.
    static func mergeIdentity(_ parts: [JobIdentityDraft]) -> JobIdentityDraft {
        func first(_ value: (JobIdentityDraft) -> String) -> String {
            parts.map(value).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        }
        return JobIdentityDraft(
            title: first(\.title),
            company: first(\.company),
            workplaceType: parts.first?.workplaceType ?? .onsite,
            remoteScope: parts.map(\.remoteScope).first { $0 != .unspecified } ?? .unspecified,
            country: first(\.country),
            regionLabel: first(\.regionLabel),
            employmentType: parts.map(\.employmentType).first { $0 != .unspecified } ?? .unspecified,
            seniority: parts.map(\.seniority).first { $0 != .unspecified } ?? .unspecified)
    }

    static func mergeRequirements(_ parts: [JobRequirementsDraft]) -> JobRequirementsDraft {
        JobRequirementsDraft(
            requiredSkills: unique(parts.flatMap(\.requiredSkills)),
            preferredSkills: unique(parts.flatMap(\.preferredSkills)),
            responsibilities: unique(parts.flatMap(\.responsibilities)))
    }

    static func mergePoints(_ parts: [JobRequirementPointsDraft]) -> JobRequirementPointsDraft {
        JobRequirementPointsDraft(
            requiredPoints: unique(parts.flatMap(\.requiredPoints)),
            preferredPoints: unique(parts.flatMap(\.preferredPoints)))
    }

    /// One reading when the parts agree; unclear when they do not.
    ///
    /// Picking one of two disagreeing readings would present the model's guess as the posting's
    /// statement. Every quote is kept either way, and the quotes are what the user goes by.
    static func mergeEligibility(_ parts: [JobEligibilityDraft]) -> JobEligibilityDraft {
        let stated = Set(parts.map(\.eligibility).filter { $0 != .unclear })
        let reading: GenWorkEligibility = stated.count == 1 ? stated.first! : .unclear
        let region = parts.first { $0.eligibility == reading && !$0.regionLabel.isEmpty }?.regionLabel
            ?? parts.first { !$0.regionLabel.isEmpty }?.regionLabel ?? ""
        // Quotes only from parts that stated something. A part reading unclear has nothing its
        // quotes support: measured on an 18,849-character posting, its unclear parts contributed
        // "A design leader might shape the work of thirty people" as work-permit evidence.
        return JobEligibilityDraft(
            eligibility: reading, regionLabel: region,
            signals: unique(parts.filter { $0.eligibility != .unclear }.flatMap(\.signals)))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased().trimmingCharacters(in: .whitespaces)).inserted }
    }
}
