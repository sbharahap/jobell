import JobFitKit
import SwiftUI
import UniformTypeIdentifiers

/// The user's evidence: resume, portfolio, write-ups. Every suggestion must cite one of these.
struct DocumentsTab: View {
    @Bindable var model: ReviewModel
    @State private var choosing = false
    @State private var pendingRemoval: ReviewModel.IndexedDocument?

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

                Section {
                    if model.indexedDocuments.isEmpty {
                        Text("Nothing yet.").foregroundStyle(.secondary)
                    }
                    ForEach(model.indexedDocuments) { document in
                        VStack(alignment: .leading) {
                            Text(document.filename).lineLimit(1).truncationMode(.middle)
                            Text("\(document.kind), \(document.passages) passages").font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            // Red set explicitly: the app-wide blue tint otherwise wins over the
                            // destructive role.
                            Button("Remove", role: .destructive) { pendingRemoval = document }
                                .tint(.red)
                        }
                    }
                } header: {
                    Text("In your documents now")
                } footer: {
                    if !model.indexedDocuments.isEmpty { Text("Swipe left on a document to remove it.") }
                }
            }
            .navigationTitle("Documents")
            .refreshable { model.refreshIndexCount() }
            .confirmationDialog(
                "Remove \(pendingRemoval?.filename ?? "this document")?",
                isPresented: .constant(pendingRemoval != nil), titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let document = pendingRemoval { model.removeDocument(document) }
                    pendingRemoval = nil
                }
                Button("Cancel", role: .cancel) { pendingRemoval = nil }
            } message: {
                Text("Its passages stop counting as evidence. The file itself is not touched. With iCloud sync on, it is removed from your Mac too.")
            }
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
