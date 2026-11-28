import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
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
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 480)
        #endif
    }
}
