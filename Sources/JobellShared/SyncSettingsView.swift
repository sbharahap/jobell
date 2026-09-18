import CloudKit
import JobellKit
import SwiftUI

/// The switch for iCloud sync, and a plain account of what it does (brief 0.4, 18).
///
/// Off until the user turns it on. The text says what leaves the device and where it goes before
/// the switch is touched, because "sync with iCloud" alone does not tell anyone that their
/// resume's text is included.
struct SyncSettingsView: View {
    @State private var requested = SyncSetting.isRequested()
    @State private var account: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Sync with iCloud", isOn: $requested)
                .onChange(of: requested) { _, on in SyncSetting.setRequested(on) }

            Text("Keeps this device and your other devices signed in to the same Apple Account in step, so a posting captured on your iPhone can be tailored on your Mac.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Label("Synced: your documents' text and passages, and the postings you analyse, with their text and analysis.", systemImage: "arrow.triangle.2.circlepath")
                Label("Not synced: screenshots and your original files. Only the text read from them is stored.", systemImage: "photo")
                Label("Stored in your private iCloud database, which only your Apple Account can read. No other server is involved.", systemImage: "lock")
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Text(status)
                .font(.caption.weight(.medium))
                .foregroundStyle(requested == SyncSetting.isActiveForThisProcess ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            if requested, SyncSetting.isActiveForThisProcess, let problem = SyncMonitor.problem() {
                Label(problem, systemImage: "exclamationmark.icloud").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let account {
                Label(account, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .task { await checkAccount() }
    }

    /// The setting is read when the store opens, so a change applies from the next launch.
    private var status: String {
        switch (requested, SyncSetting.isActiveForThisProcess) {
        case (true, true): "Sync is on."
        case (false, false): "Sync is off. Everything stays on this device."
        case (true, false): "Sync turns on the next time you open Jobell."
        case (false, true): "Sync turns off the next time you open Jobell. What already synced stays in your iCloud until you remove it there."
        }
    }

    private func checkAccount() async {
        guard let status = try? await CKContainer(identifier: SyncSetting.cloudKitContainer).accountStatus() else { return }
        switch status {
        case .available: account = nil
        case .noAccount: account = "This device is not signed in to iCloud, so nothing would sync."
        case .restricted: account = "iCloud is restricted on this device, so nothing would sync."
        case .temporarilyUnavailable: account = "iCloud is temporarily unavailable on this device."
        default: account = "iCloud could not be checked on this device."
        }
    }
}
