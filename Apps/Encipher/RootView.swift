import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var scenePhase

    /// The device has Touch ID / Face ID but Encipher isn't set up to use it yet.
    private var biometricHint: String? {
        if model.isBiometryLocked, model.availableBiometry != .none {
            return model.biometryLockedMessage
        }
        guard model.biometricOption == nil, model.availableBiometry != .none, model.biometricStatus.passwordNotice == nil else { return nil }
        return String(localized: "To unlock with \(model.availableBiometry.displayName), turn it on in Settings › General after unlocking.")
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if let recoveryKey = model.pendingRecoveryKey {
                RecoveryKeyView(recoveryKey: recoveryKey) {
                    model.pendingRecoveryKey = nil
                    #if os(macOS)
                    BrowserSetup.offerAfterOnboarding()
                    #endif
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
                        biometricHint: biometricHint,
                        unlockWithPassword: { await model.unlock(password: $0) },
                        unlockWithRecoveryKey: { await model.unlock(recoveryKey: $0) },
                        keepThisDevicesKey: model.vaultKeyWasReplaced ? { secret, isRecoveryKey in
                            isRecoveryKey
                                ? await model.unlock(recoveryKey: secret, keepingThisDevicesKey: true)
                                : await model.unlock(password: secret, keepingThisDevicesKey: true)
                        } : nil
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
        .preferredColorScheme(appearance.colorScheme)
        // No "later" option: iCloud reports the deletion once, so the choice has to be made now.
        .alert("Your Vault Was Removed from iCloud", isPresented: $model.vaultRemovedFromICloud) {
            Button("Keep and Upload Again") { Task { await model.keepVaultAndUploadAgain() } }
            Button("Delete from This Device", role: .destructive) { Task { await model.deleteVaultFromThisDevice() } }
        } message: {
            Text("Another device or iCloud settings deleted this vault's data from iCloud. This device still has a full copy. Upload it again to keep syncing, or delete it here too. Deleting can't be undone unless you have a backup.")
        }
        #if os(macOS)
        .frame(minWidth: 860, minHeight: 520)
        .background(WindowFiller())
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

#if os(macOS)
/// Sizes the main window to fill the screen (minus the menu bar and Dock) when it first appears.
private struct WindowFiller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window, let screen = window.screen ?? NSScreen.main else { return }
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = false
            }
            window.setFrame(screen.visibleFrame, display: true)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif
