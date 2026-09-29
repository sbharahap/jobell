import AppIntents
import JobellKit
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
struct JobelliOSApp: App {
    @State private var model = ReviewModel()
    @Environment(\.scenePhase) private var phase
    @State private var tab = "posting"

    init() {
        // Before the store opens, so a sync failure at startup is caught.
        SyncSetting.importLegacySettingIfUnset()
        SyncMonitor.start()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("Posting", systemImage: "doc.text.magnifyingglass", value: "posting") { PostingTab(model: model) }
                Tab("Documents", systemImage: "folder", value: "documents") { DocumentsTab(model: model) }
                Tab("Postings", systemImage: "list.bullet.rectangle", value: "postings") {
                    PostingsTab(model: model) { tab = "posting" }
                }
            }
            // Light always, by the user's choice, with Jobell blue as the tint.
            .preferredColorScheme(.light)
            .tint(Theme.brand)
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
                adoptSharedCapture()
                model.refreshIndexCount()
                model.refreshModelReadiness()
            }
            .onChange(of: phase) { _, now in
                if now == .active {
                    // A posting analysed in the share sheet, handed over to be finished here.
                    adoptSharedCapture()
                    model.refreshModelReadiness()
                    // Picks up what synced while the app was away, merged into single records.
                    model.refreshIndexCount()
                    model.refreshSavedPostings()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange).receive(on: RunLoop.main)) { _ in
                model.refreshSavedPostings()
                model.refreshIndexCount()
            }
        }
    }
}

extension JobelliOSApp {
    /// Opens on the Posting tab when the share sheet handed something over, or the analysis
    /// would load into a tab the user is not looking at.
    private func adoptSharedCapture() {
        guard let capture = SharedCapture.take() else { return }
        model.adopt(capture)
        tab = "posting"
    }
}

nonisolated extension JobelliOSApp: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [JobellAppIntents.self] }
}

extension ReviewModel {
    var isFailed: Bool { if case .failed = stage { return true } else { return false } }
    var failureMessage: String? { if case .failed(let message) = stage { return message } else { return nil } }
}
