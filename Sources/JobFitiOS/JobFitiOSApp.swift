import AppIntents
import JobFitKit
import SwiftUI

/// The iPhone app (brief 18, 19): capture a posting, analyse it, check it against the documents,
/// track it and be reminded.
///
/// Resume review is not here, by the user's decision on 2026-09-15 and as brief 19 designs it.
/// A first version listed suggestions as cards, and the user pointed out what that loses: judging
/// a rewrite needs the document around it - which role it sits under, which line is next to it.
/// The Binus case showed why: a swapped project only looked wrong under its internship heading.
/// Review and export happen on the Mac, against the whole resume.
@main
struct JobFitiOSApp: App {
    @State private var model = ReviewModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Posting", systemImage: "doc.text.magnifyingglass") { PostingTab(model: model) }
                Tab("Documents", systemImage: "folder") { DocumentsTab(model: model) }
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
                if now == .active {
                    model.refreshModelReadiness()
                    // Picks up what synced while the app was away, merged into single records.
                    model.refreshIndexCount()
                }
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
