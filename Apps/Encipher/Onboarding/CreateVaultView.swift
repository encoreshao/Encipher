import EncipherVault
import SwiftUI

struct CreateVaultView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    private var minimumLength: Int { VaultSession.minimumPasswordLength }

    private var canSubmit: Bool {
        password.count >= minimumLength && password == confirmation && !isWorking
    }

    var body: some View {
        Form {
            Section {
                SecureField("Master password", text: $password)
                    .accessibilityIdentifier("createVault.password")
                SecureField("Confirm master password", text: $confirmation)
                    .accessibilityIdentifier("createVault.confirmation")
            } header: {
                Text("Create Your Vault")
            } footer: {
                Text("Use at least \(minimumLength) characters. Encipher can't reset this password: if you forget it, only your recovery key can open the vault.")
            }

            if model.iCloudCheckFailed {
                Label(
                    "Couldn't reach iCloud to check for an existing vault. If you already use Encipher on another device, connect to the internet and reopen the app instead of creating a new vault.",
                    systemImage: "icloud.slash"
                )
                .foregroundStyle(.orange)
            }

            if !confirmation.isEmpty && password != confirmation {
                Text("The passwords don't match.")
                    .foregroundStyle(.orange)
            }
            if let error {
                Text(error)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await submit() }
            } label: {
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Create Vault")
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .formStyle(.grouped)
        .frame(maxWidth: 520)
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
