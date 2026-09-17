import JobFitKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Analyse with JobFit" in the share sheet (decision 6).
///
/// Reads the shared screenshots or text, analyses the posting, and offers Track. What needs the
/// documents - the comparison, which loads the embedding model, and the reminder - stays in the
/// app: an extension has little memory and time, and may not open its app, so the analysis is
/// handed over through the app group and the app shows it without running it again.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareView(state: state) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: root.preferredColorScheme(.light).tint(Theme.brand))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await state.run(providers: items.flatMap { $0.attachments ?? [] }) }
    }
}

@MainActor
@Observable
final class ShareState {
    enum Phase { case reading, analysing, done, failed(String) }

    let model = ReviewModel()
    var phase: Phase = .reading

    func run(providers: [NSItemProvider]) async {
        if let unavailable = ModelReadiness.explanation() {
            phase = .failed(unavailable)
            return
        }
        let images = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        do {
            if !images.isEmpty {
                model.postingText = try await readScreenshots(images)
                model.postingKind = "screenshot"
            } else if let textProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) {
                model.postingText = try await textProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String ?? ""
                model.postingKind = "paste"
            }
        } catch {
            phase = .failed("The shared screenshots could not be read: \(error.localizedDescription)")
            return
        }
        guard !model.postingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed("Nothing readable was shared. Share a screenshot of the posting, or its text.")
            return
        }

        phase = .analysing
        await model.analysePosting()
        if case .failed(let message) = model.stage {
            phase = .failed(message)
            return
        }
        handOver()
        phase = .done
    }

    func track() {
        model.trackPosting()
        handOver()
    }

    /// Written after analysing and again after Track, so the app sees the latest state.
    private func handOver() {
        guard let result = model.lastResult else { return }
        try? SharedCapture(postingText: model.postingText, kind: model.postingKind,
                           extraction: result.extraction, refusedStages: result.refusedStages,
                           tracked: model.isTracked).save()
    }

    /// The images are written to temporary files for OCR and deleted straight after: only the
    /// text is kept (brief 18).
    private func readScreenshots(_ providers: [NSItemProvider]) async throws -> String {
        var urls: [URL] = []
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        for (index, provider) in providers.enumerated() {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadDataRepresentation(for: .image) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? CocoaError(.fileReadCorruptFile)) }
                }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(index)-\(UUID().uuidString).png")
            try data.write(to: url)
            urls.append(url)
        }
        return try await ScreenshotOCR.recognizeText(at: urls)
    }
}

struct ShareView: View {
    @Bindable var state: ShareState
    let close: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                switch state.phase {
                case .reading:
                    Section { ProgressView("Reading the screenshots…") }
                case .analysing:
                    Section { ProgressView("Analysing the posting…") }
                        footer: { Text("Usually around ten seconds.") }
                case .failed(let message):
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                case .done:
                    result
                }
            }
            .navigationTitle("JobFit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        }
    }

    @ViewBuilder private var result: some View {
        let model = state.model
        if let extraction = model.extraction {
            Section {
                Text(extraction.title ?? "Untitled role").font(.headline)
                if let company = extraction.company, !company.isEmpty { Text(company).foregroundStyle(.secondary) }
            }
            if !model.postingWarnings.isEmpty {
                Section {
                    ForEach(model.postingWarnings, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            if let summary = model.eligibilitySummary {
                Section("Work permit and location") {
                    Text(summary)
                    ForEach(extraction.eligibility == .unclear ? [] : extraction.eligibilitySignals, id: \.self) {
                        Text("\u{201C}\($0)\u{201D}").font(.caption).italic().foregroundStyle(.secondary)
                    }
                }
            }
            if let message = model.postingMessage {
                Section { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            Section {
                Button(model.isTracked ? "Tracked" : "Track this posting") { state.track() }
                    .disabled(model.isTracked)
            } footer: {
                Text("Saved to Postings in JobFit. Open the app to check it against your documents and set a reminder; it is already loaded there.")
            }
        }
    }
}
