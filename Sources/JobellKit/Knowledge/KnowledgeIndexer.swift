import Foundation

/// Ingests a folder of documents into the store: extract, chunk, embed, save.
@MainActor
public struct KnowledgeIndexer {
    public struct Report: Sendable {
        public var documents = 0
        public var chunks = 0
        public var truncatedChunks = 0
        public var skipped: [(filename: String, reason: String)] = []
        public var embedMS = 0
    }

    let store: KnowledgeStore
    let embedder: ContextualEmbedder

    public init(store: KnowledgeStore, embedder: ContextualEmbedder) {
        self.store = store
        self.embedder = embedder
    }

    public func ingest(folder: URL) async throws -> Report {
        try await ingest(files: [folder])
    }

    /// Indexes a mixed selection of files and folders.
    ///
    /// Both, because a person choosing documents thinks in files. Folders are expanded so a
    /// whole directory still works, and indexing is additive: adding a second batch later keeps
    /// the first, and re-adding the same file replaces its own passages rather than duplicating
    /// them.
    public func ingest(files selection: [URL]) async throws -> Report {
        let files = Self.expand(selection)
        var report = Report()
        let ingestor = DocumentIngestor()
        let chunker = SemanticChunker()

        for file in files {
            let filename = file.lastPathComponent
            let text: String
            do {
                text = try await ingestor.extractTextReadingImages(from: file)
            } catch {
                // Brief 10: a document that cannot be read is named, not skipped in silence.
                report.skipped.append((filename, error.localizedDescription))
                continue
            }

            let kind = DocumentIngestor.inferKind(from: filename)
            let documentID = Self.identifier(for: filename)
            let document = StoredDocument(
                id: documentID, kind: kind, filename: filename, addedAt: Date(), rawText: text
            )

            let pieces = chunker.chunk(text, documentKind: kind)
            let start = ContinuousClock.now
            var stored: [StoredChunk] = []
            for piece in pieces {
                for part in try fitToTokenBudget(piece.text) {
                    let embedding = try embedder.embed(part)
                    stored.append(StoredChunk(
                        // Readable on purpose: an evidence id a human can read is one they
                        // can check.
                        id: "\(documentID)#\(stored.count)",
                        text: part,
                        sectionLabel: piece.sectionLabel,
                        order: stored.count,
                        pageNumber: piece.pageNumber,
                        embedding: embedding
                    ))
                }
            }
            let elapsed = start.duration(to: .now)
            report.embedMS += Int(elapsed.components.seconds * 1000
                + elapsed.components.attoseconds / 1_000_000_000_000_000)

            try store.insert(document: document, chunks: stored)
            report.documents += 1
            report.chunks += stored.count
        }
        report.truncatedChunks = embedder.truncatedChunks
        return report
    }

    /// Splits a chunk until every part fits the embedder's token limit.
    ///
    /// The chunker works in words because it has no embedder, but words do not predict tokens:
    /// measured on these documents the ratio runs from 1.6 to 11.6, so a 112-word chunk and a
    /// 160-word chunk both hit the 256-token ceiling while other chunks twice as long do not.
    /// Anything past the ceiling is dropped by the model without a word, and the dropped part is
    /// the tail, which is where the technology names sit. So the budget is enforced by measuring.
    func fitToTokenBudget(_ text: String) throws -> [String] {
        let limit = embedder.maximumTokens - 8  // leave room for the model's own boundary tokens
        guard try embedder.tokenCount(text) > limit else { return [text] }

        let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard lines.count > 1 else { return try splitLongLine(text, limit: limit) }

        // Keep the first line on every part: a bullet citing a technology is not usable evidence
        // if the reader cannot tell which project it belongs to.
        let title = lines[0]
        var parts: [String] = []
        var current = [title]

        for line in lines.dropFirst() {
            let candidate = (current + [line]).joined(separator: "\n")
            if try embedder.tokenCount(candidate) > limit, current.count > 1 {
                parts.append(current.joined(separator: "\n"))
                current = [title, line]
            } else {
                current.append(line)
            }
        }
        if current.count > 1 { parts.append(current.joined(separator: "\n")) }
        if parts.isEmpty { parts = [text] }

        // A single line can still be over budget on its own, so each part is checked again.
        var settled: [String] = []
        for part in parts {
            if try embedder.tokenCount(part) > limit {
                settled.append(contentsOf: try splitLongLine(part, limit: limit))
            } else {
                settled.append(part)
            }
        }
        return settled
    }

    /// Last resort for one very long line: split on sentences, then on words, so the loop always
    /// terminates rather than handing back something still over budget.
    func splitLongLine(_ text: String, limit: Int) throws -> [String] {
        var units = text.components(separatedBy: ". ").map { $0.hasSuffix(".") ? $0 : $0 + "." }
        if units.count == 1 {
            units = text.split(separator: " ").map(String.init)
        }
        var parts: [String] = []
        var current: [String] = []
        for unit in units {
            let candidate = (current + [unit]).joined(separator: " ")
            if try embedder.tokenCount(candidate) > limit, !current.isEmpty {
                parts.append(current.joined(separator: " "))
                current = [unit]
            } else {
                current.append(unit)
            }
        }
        if !current.isEmpty { parts.append(current.joined(separator: " ")) }
        return parts.isEmpty ? [text] : parts
    }

    /// Turns a mixed selection into the list of files worth reading: folders expanded, one
    /// level deep, and anything unsupported dropped. Sorted so a re-run assigns the same ids.
    ///
    /// `nonisolated` because it only reads the filesystem. Inheriting the type's main-actor
    /// isolation would force every caller onto the main thread for no reason.
    public nonisolated static func expand(_ selection: [URL]) -> [URL] {
        var files: [URL] = []
        for url in selection {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                files.append(contentsOf: (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil)) ?? [])
            } else {
                files.append(url)
            }
        }
        // Unsupported files are kept, so the reader names them in the report. Filtering them here
        // dropped a folder's Word or Keynote portfolio before any report existed, in silence.
        // Hidden files are the one exception: ".DS_Store" is not something the user chose.
        return files
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Slug of the filename, so chunk ids stay stable and readable across re-ingestion.
    static func identifier(for filename: String) -> String {
        let base = (filename as NSString).deletingPathExtension.lowercased()
        let slug = base.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(slug).split(separator: "-").joined(separator: "-")
    }
}
