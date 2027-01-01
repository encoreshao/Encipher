import EncipherUtilities
import EncipherVault
import SwiftUI

struct CreateVaultView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    private var minimumLength: Int { VaultSession.minimumPasswordLength }

    private var isHardToGuess: Bool {
        PasswordStrength.bits(of: password) >= PasswordStrength.minimumMasterBits
    }

    private var canSubmit: Bool {
        password.count >= minimumLength && isHardToGuess && password == confirmation && !isWorking
    }

    var body: some View {
        AuthLayout(
            title: "Create Your Vault",
            message: "Choose a master password. It's the only password you'll need to remember."
        ) {
            VStack(spacing: 12) {
                SecureField("Master password", text: $password)
                    .accessibilityIdentifier("createVault.password")
                    .authField()
                SecureField("Confirm master password", text: $confirmation)
                    .accessibilityIdentifier("createVault.confirmation")
                    .onSubmit { Task { await submit() } }
                    .authField()

                VStack(alignment: .leading, spacing: 6) {
                    Requirement(text: "At least \(minimumLength) characters", isMet: password.count >= minimumLength)
                    Requirement(text: "Hard to guess, such as three unrelated words", isMet: isHardToGuess)
                    Requirement(text: "Passwords match", isMet: !confirmation.isEmpty && password == confirmation)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)

                if model.iCloudCheckFailed {
                    Label(
                        "Couldn't reach iCloud to check for an existing vault. If you already use Encipher on another device, connect to the internet and reopen the app instead of creating a new vault.",
                        systemImage: "icloud.slash"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
                if let error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Button {
                    Task { await submit() }
                } label: {
                    ZStack {
                        Text("Create Vault").opacity(isWorking ? 0 : 1)
                        if isWorking {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)

                Text("Encipher can't reset this password. If you forget it, only your recovery key can open the vault.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        }
    }

    private func submit() async {
        guard canSubmit else { return }
        isWorking = true
        error = await model.createVault(password: password)
        isWorking = false
        if error == nil {
            password = ""
            confirmation = ""
        }
    }
}

private struct Requirement: View {
    let text: LocalizedStringKey
    let isMet: Bool

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: isMet ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isMet ? .green : .secondary)
        }
        .font(.callout)
        .foregroundStyle(isMet ? .primary : .secondary)
        .accessibilityValue(isMet ? Text("Done") : Text("Not yet"))
    }
}
