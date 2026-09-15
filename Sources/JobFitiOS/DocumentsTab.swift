import JobFitKit
import SwiftUI
import UniformTypeIdentifiers

/// The user's evidence: resume, portfolio, write-ups. Every suggestion must cite one of these.
struct DocumentsTab: View {
    @Bindable var model: ReviewModel
    @State private var choosing = false

    private var types: [UTType] {
        DocumentIngestor.supportedExtensions.union(DocumentIngestor.exportFirstExtensions)
            .compactMap { UTType(filenameExtension: $0) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { choosing = true } label: { Label("Add documents", systemImage: "plus") }
                    if let message = model.indexMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("PDF, Word, rich text, Markdown or images. Slides need exporting to PDF first. Suggestions may only use facts these contain.")
                }
                Section("iCloud") { SyncSettingsView() }

                Section("In your documents now") {
                    if model.indexedDocuments.isEmpty {
                        Text("Nothing yet.").foregroundStyle(.secondary)
                    }
                    ForEach(model.indexedDocuments) { document in
                        VStack(alignment: .leading) {
                            Text(document.filename).lineLimit(1).truncationMode(.middle)
                            Text("\(document.kind), \(document.passages) passages").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Documents")
            .refreshable { model.refreshIndexCount() }
            .fileImporter(isPresented: $choosing, allowedContentTypes: types, allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task { await model.indexDocuments(from: Self.localCopies(of: urls)) }
            }
        }
    }

    /// Files picked on iOS are only readable while their security scope is open. They are copied
    /// under their own names, which the index uses as document identifiers, so re-adding a file
    /// replaces its passages instead of duplicating them.
    static func localCopies(of urls: [URL]) -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return urls.compactMap { url in
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            return (try? FileManager.default.copyItem(at: url, to: copy)) != nil ? copy : nil
        }
    }
}
