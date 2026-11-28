import EncipherCrypto
import SwiftUI

/// Returns nil on success or a message to show.
typealias UnlockAction = @MainActor (String) async -> String?

struct BiometricOption {
    let kind: BiometryKind
    /// Prompt as soon as the lock screen is shown (iOS and AutoFill). On macOS a surprise
    /// Touch ID sheet after auto-lock is more annoying than helpful, so it waits for a click.
    let autoPrompt: Bool
    let unlock: @MainActor () async -> String?
}

struct UnlockView: View {
    var title = "Encipher is Locked"
    var notice: String?
    var biometric: BiometricOption?
    let unlockWithPassword: UnlockAction
    let unlockWithRecoveryKey: UnlockAction

    @Environment(\.scenePhase) private var scenePhase
    @State private var useRecoveryKey = false
    @State private var secret = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var hasAutoPrompted = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.bold())

            if let notice {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            Group {
                if useRecoveryKey {
                    TextField("Recovery key", text: $secret)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                } else {
                    SecureField("Master password", text: $secret)
                }
            }
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("unlock.secret")
            .focused($isFocused)
            .onSubmit { Task { await submit() } }
            .frame(maxWidth: 360)

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await submit() }
            } label: {
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Unlock")
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(secret.isEmpty || isWorking)

            if let biometric {
                Button {
                    Task { await promptBiometrics() }
                } label: {
                    Label("Unlock with \(biometric.kind.displayName)", systemImage: biometric.kind.systemImage)
                }
                .disabled(isWorking)
            }

            Button(useRecoveryKey ? "Use Master Password" : "Use Recovery Key") {
                useRecoveryKey.toggle()
                secret = ""
                error = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(32)
        .onAppear { isFocused = true }
        .task {
            if scenePhase == .active { await autoPrompt() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await autoPrompt() }
            case .background: hasAutoPrompted = false
            default: break
            }
        }
    }

    private func submit() async {
        guard !secret.isEmpty, !isWorking else { return }
        isWorking = true
        error = useRecoveryKey ? await unlockWithRecoveryKey(secret) : await unlockWithPassword(secret)
        isWorking = false
        if error == nil {
            secret = ""
        }
    }

    private func autoPrompt() async {
        guard let biometric, biometric.autoPrompt, !hasAutoPrompted else { return }
        hasAutoPrompted = true
        await promptBiometrics()
    }

    private func promptBiometrics() async {
        guard let biometric, !isWorking else { return }
        isWorking = true
        error = await biometric.unlock()
        isWorking = false
    }
}
