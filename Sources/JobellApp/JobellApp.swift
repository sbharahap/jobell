import AppIntents
import FoundationModels
import JobellKit
import SwiftUI

/// The app vends the framework's intents, so the system indexes them from the containing bundle
/// as well as from the widget.
nonisolated extension JobellApp: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [JobellAppIntents.self] }
}
#if canImport(AppKit)
import AppKit
#endif

@main
struct JobellApp: App {
    init() {
        #if canImport(AppKit)
        // Run as a Swift Package executable, the process launches as a background accessory and
        // its window never comes to front. Force a normal app activation so the window shows.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        #endif
        // Says at launch whether the model is usable at all. A sandboxed app can fail here in
        // ways the command line tool never does, and without this the first symptom is a screen
        // that never stops loading.
        SyncSetting.importLegacySettingIfUnset()
        SyncMonitor.start()
        log.info("launch: model availability \(String(describing: SystemLanguageModel.default.availability), privacy: .public)")
        log.info("launch: store \(KnowledgeStore.defaultURL().path, privacy: .public)")
    }

    var body: some Scene {
        WindowGroup("Tailor resume") {
            ResumeReviewScreen()
                // Light always, by the user's choice: the dark backgrounds made the resume and the
                // suggestions hard to read.
                .preferredColorScheme(.light)
                .tint(Theme.brand)
        }
        .defaultSize(width: 1180, height: 820)

        // Jobell > Settings (Cmd-,), where macOS users look for it.
        Settings {
            Form { SyncSettingsView() }
                .padding()
                .frame(width: 460)
                .preferredColorScheme(.light)
                .tint(Theme.brand)
        }
    }
}
