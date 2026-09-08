import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

@main
struct JobFitApp: App {
    init() {
        #if canImport(AppKit)
        // Run as a Swift Package executable, the process launches as a background accessory and
        // its window never comes to front. Force a normal app activation so the window shows.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        #endif
    }

    var body: some Scene {
        WindowGroup("Tailor resume") {
            ResumeReviewScreen()
        }
        .defaultSize(width: 1180, height: 820)
    }
}
