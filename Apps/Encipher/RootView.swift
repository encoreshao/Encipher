import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        Group {
            if let recoveryKey = model.pendingRecoveryKey {
                RecoveryKeyView(recoveryKey: recoveryKey) {
                    model.pendingRecoveryKey = nil
                }
            } else {
                switch model.phase {
                case .loading:
                    ProgressView()
                case .checkingICloud:
                    ProgressView("Looking for your vault in iCloud…")
                case .noVault:
                    CreateVaultView()
                case .locked:
                    UnlockView(
                        notice: model.biometricStatus.passwordNotice,
                        biometric: model.biometricOption,
                        unlockWithPassword: { await model.unlock(password: $0) },
                        unlockWithRecoveryKey: { await model.unlock(recoveryKey: $0) }
                    )
                case .unlocked:
                    VaultListView()
                case .failed(let message):
                    ContentUnavailableView(
                        "Can't Open Vault",
                        systemImage: "exclamationmark.triangle",
                        description: Text(message)
                    )
                }
            }
        }
        // No "later" option: iCloud reports the deletion once, so the choice has to be made now.
        .alert("Your Vault Was Removed from iCloud", isPresented: $model.vaultRemovedFromICloud) {
            Button("Keep and Upload Again") { Task { await model.keepVaultAndUploadAgain() } }
            Button("Delete from This Device", role: .destructive) { Task { await model.deleteVaultFromThisDevice() } }
        } message: {
            Text("Another device or iCloud settings deleted this vault's data from iCloud. This device still has a full copy. Upload it again to keep syncing, or delete it here too. Deleting can't be undone unless you have a backup.")
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 480)
        #else
        // iOS snapshots the screen for the app switcher before the async lock completes.
        .overlay {
            if scenePhase != .active {
                ZStack {
                    Rectangle().fill(.background)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                }
                .ignoresSafeArea()
            }
        }
        #endif
    }
}
