import Foundation
import JobFitKit
import Observation

/// State for the resume review screen.
///
/// Every decision goes through `decide`, so `finalText` can never drift from what the user chose,
/// and the export gate is computed from the same session the document is rendered from.
@MainActor
@Observable
final class ReviewModel {
    enum Stage {
        case empty
        case loading(String)
        case ready
        case failed(String)
    }

    var stage: Stage = .empty
    var document: ResumeDocument?
    var session = TailoringSession(suggestions: [])
    var templateURL: URL?
    /// Requirements from the posting being tailored against. Typed in for now; a later screen
    /// will fill this from an analysed posting.
    var requirements: String = ""
    var exportMessage: String?

    /// The document as it would be exported: every accepted and manually edited line applied,
    /// every rejected one left alone. Shown live so the user always sees the whole resume as it
    /// will be, not a pile of loose cards (brief 16.1).
    var previewDocument: ResumeDocument? {
        document?.applying(session.suggestions)
    }

    var reviewedCount: Int { session.reviewedCount }
    var totalCount: Int { session.suggestions.count }
    var canExport: Bool { session.canExport && !session.suggestions.isEmpty }

    func suggestion(forSlot slotID: String) -> Suggestion? {
        session.suggestions.first { $0.anchorRange.slotID == slotID }
    }

    func loadTemplate(_ url: URL) {
        do {
            let source = try String(contentsOf: url, encoding: .utf8)
            document = LaTeXResumeParser().parse(source)
            templateURL = url
            session = TailoringSession(suggestions: [])
            stage = .ready
        } catch {
            stage = .failed("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    func generateSuggestions() async {
        guard let document else { return }
        let lines = document.tailorableLines
        guard !lines.isEmpty else {
            stage = .failed("No bullet lines were found in that resume, so there is nothing to tailor.")
            return
        }
        stage = .loading("Reading your documents and drafting suggestions…")
        do {
            let embedder = try ContextualEmbedder()
            try await embedder.prepare()
            let store = try KnowledgeStore(url: KnowledgeStore.defaultURL())
            let candidates = try store.candidates()
            guard !candidates.isEmpty else {
                stage = .failed("No documents have been indexed yet, so there is no evidence to draw on.")
                return
            }
            let outcome = try await ResumeTailor(embedder: embedder).suggest(
                lines: lines,
                requirements: requirements.split(separator: "\n").map(String.init),
                against: candidates
            )
            session = outcome.session
            stage = .ready
        } catch {
            // Brief 10: say what went wrong rather than showing an empty list that looks like
            // "no suggestions".
            stage = .failed(error.localizedDescription)
        }
    }

    func decide(_ suggestionID: String, _ status: SuggestionStatus, manualText: String? = nil) {
        guard let index = session.suggestions.firstIndex(where: { $0.id == suggestionID }) else { return }
        session.suggestions[index].apply(status, manualText: manualText)
    }

    func exportPDF(to url: URL) {
        guard let previewDocument else { return }
        do {
            let data = try ResumePDFRenderer(maxPages: 2).render(previewDocument)
            try data.write(to: url)
            exportMessage = "Saved to \(url.lastPathComponent)."
        } catch {
            exportMessage = error.localizedDescription
        }
    }
}
