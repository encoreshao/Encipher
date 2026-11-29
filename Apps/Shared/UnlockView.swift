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
        AuthLayout(
            title: title,
            message: notice ?? (useRecoveryKey ? "Enter your recovery key." : "Enter your master password to unlock your vault.")
        ) {
            VStack(spacing: 12) {
                Group {
                    if useRecoveryKey {
                        TextField("Recovery key", text: $secret)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                    } else {
                        SecureField("Master password", text: $secret)
                    }
                }
                .accessibilityIdentifier("unlock.secret")
                .focused($isFocused)
                .onSubmit { Task { await submit() } }
                .authField()

                if let error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task { await submit() }
                } label: {
                    ZStack {
                        Text("Unlock").opacity(isWorking ? 0 : 1)
                        if isWorking {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(secret.isEmpty || isWorking)

                if let biometric {
                    Button {
                        Task { await promptBiometrics() }
                    } label: {
                        Label("Unlock with \(biometric.kind.displayName)", systemImage: biometric.kind.systemImage)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isWorking)
                }

                Button(useRecoveryKey ? "Use Master Password" : "Use Recovery Key") {
                    useRecoveryKey.toggle()
                    secret = ""
                    error = nil
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .padding(.top, 4)
            }
        }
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

/// The centred brand layout shared by the lock, create-vault and recovery-key screens.
struct AuthLayout<Content: View>: View {
    let title: String
    var message: String?
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 14) {
                        BrandMark()
                            .frame(width: 76, height: 76)
                            .shadow(color: BrandMark.indigo.opacity(0.3), radius: 12, y: 6)
                        Text(title)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)
                        if let message {
                            Text(message)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content
                }
                .frame(maxWidth: 380)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            LinearGradient(
                colors: [BrandMark.indigo.opacity(0.10), BrandMark.teal.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
    }
}

extension View {
    /// A tall rounded field, easier to hit than the default bordered style on both platforms.
    func authField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1))
            }
    }
}
