import AppIntents
import JobFitKit
import SwiftUI

/// The iPhone app (brief 18). A full app rather than a companion: it captures postings, reads
/// documents, checks them, tracks, reminds and reviews. Its natural job is capture - a screenshot
/// of a posting seen on a phone - but nothing here depends on the Mac.
@main
struct JobFitiOSApp: App {
    @State private var model = ReviewModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Posting", systemImage: "doc.text.magnifyingglass") { PostingTab(model: model) }
                Tab("Documents", systemImage: "folder") { DocumentsTab(model: model) }
                Tab("Resume", systemImage: "text.badge.checkmark") { ResumeTab(model: model) }
                Tab("Tracked", systemImage: "checklist") { TrackedTab() }
            }
            // One place for long work and failures, whichever tab started them.
            .overlay {
                if case .working(let message) = model.stage {
                    WorkingPanel(message: message)
                        .background(.regularMaterial)
                }
            }
            .alert("Something went wrong", isPresented: .constant(model.isFailed)) {
                Button("OK") { model.stage = .setup }
            } message: {
                Text(model.failureMessage ?? "")
            }
            .task {
                model.refreshIndexCount()
                model.refreshModelReadiness()
            }
            .onChange(of: phase) { _, now in
                if now == .active { model.refreshModelReadiness() }
            }
        }
    }
}

nonisolated extension JobFitiOSApp: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [JobFitAppIntents.self] }
}

extension ReviewModel {
    var isFailed: Bool { if case .failed = stage { return true } else { return false } }
    var failureMessage: String? { if case .failed(let message) = stage { return message } else { return nil } }
}
