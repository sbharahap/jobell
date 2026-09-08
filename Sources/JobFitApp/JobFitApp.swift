import SwiftUI

@main
struct JobFitApp: App {
    var body: some Scene {
        WindowGroup("Tailor resume") {
            ResumeReviewScreen()
        }
        .defaultSize(width: 1180, height: 820)
    }
}
