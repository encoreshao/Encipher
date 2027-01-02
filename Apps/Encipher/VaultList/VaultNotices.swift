import EncipherVault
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

/// An additional vault's iCloud data disappeared, but this device still has a full copy.
struct MissingVaultNotice: View {
    let vault: VaultSession.VaultSummary
    @Environment(AppModel.self) private var model
    @State private var isDeleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("“\(vault.name)” was removed from iCloud", systemImage: "icloud.slash")
                .font(.headline)
            Text("This device still has a full copy. Upload it again to keep syncing, or delete it from every device.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Keep and Upload Again") { Task { await model.uploadAgain(vaultID: vault.id) } }
                Button("Delete Vault…", role: .destructive) { isDeleting = true }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("Delete “\(vault.name)”?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete Vault", role: .destructive) { Task { _ = await model.removeVault(vault.id) } }
        } message: {
            Text("Its \(vault.itemCount) item(s) will be deleted from all your devices. This can't be undone.")
        }
    }
}

struct UpdateNotice: View {
    let version: String
    let page: URL
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Encipher \(version) is available.", systemImage: "arrow.down.circle")
                .font(.headline)
            HStack {
                Link("Open App Store", destination: page)
                Button("Not Now") { model.updates.dismissAnnouncement() }
            }
        }
        .padding(.vertical, 4)
    }
}

/// This device switched to another iCloud account, which has never had this vault.
struct AccountChangedNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("A different iCloud account is signed in", systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.headline)
            Text("Sync is off so this vault isn't uploaded to the wrong account. Your items stay on this device, and the old account keeps its copy.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Sync with This Account") { Task { await model.syncWithCurrentAccount() } }
                Button("Keep Sync Off") { model.setKeepsSyncOff(true) }
            }
        }
        .padding(.vertical, 4)
    }
}
