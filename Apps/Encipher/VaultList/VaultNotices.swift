import SwiftUI

/// Shown when a different vault arrived from iCloud, typically because this device created its
/// own while offline. Combining keeps every device on one vault.
struct OtherVaultNotice: View {
    @Environment(AppModel.self) private var model
    @State private var isCombining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Another Encipher vault was found in iCloud", systemImage: "square.stack.3d.up")
                .font(.headline)
            Text("Your other devices probably use it. Combine to move this device's items into it, so all your devices share one vault.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Combine Vaults…") { isCombining = true }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $isCombining) {
            NavigationStack {
                ConfirmWithPasswordView(
                    title: "Combine Vaults",
                    explanation: "Enter the master password of the vault from iCloud. This device's items will be moved into it and this device's separate vault removed, here and in iCloud.",
                    actionLabel: "Combine"
                ) { await model.combineIntoOtherVault(password: $0) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isCombining = false }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 280)
            #endif
        }
    }
}

/// Edits made here before the vault key was rotated elsewhere open only with this device's previous password.
struct UnsentEditsNotice: View {
    @Environment(AppModel.self) private var model
    @State private var isRecovering = false
    @State private var isDiscarding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(model.unsentEditCount) edit(s) made on this device need your previous master password", systemImage: "clock.arrow.circlepath")
                .font(.headline)
            Text("The vault key was changed on another device before these edits were uploaded.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Recover Edits…") { isRecovering = true }
                Button("Discard…", role: .destructive) { isDiscarding = true }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Discard these edits?", isPresented: $isDiscarding, titleVisibility: .visible) {
            Button("Discard Edits", role: .destructive) { Task { await model.discardUnsentEdits() } }
        } message: {
            Text("The edits made on this device will be lost. This can't be undone.")
        }
        .sheet(isPresented: $isRecovering) {
            NavigationStack {
                ConfirmWithPasswordView(
                    title: "Recover Edits",
                    explanation: "Enter the master password you used on this device before the change.",
                    actionLabel: "Recover"
                ) { await model.recoverUnsentEdits(previousPassword: $0) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isRecovering = false }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 280)
            #endif
        }
    }
}
