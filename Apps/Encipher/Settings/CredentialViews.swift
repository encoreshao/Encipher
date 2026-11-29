import EncipherVault
import SwiftUI

struct ChangePasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var isWorking = false

    private var canSubmit: Bool {
        !current.isEmpty && new.count >= VaultSession.minimumPasswordLength && new == confirmation && !isWorking
    }

    var body: some View {
        Form {
            Section {
                SecureField("Current master password", text: $current)
                    .accessibilityIdentifier("changePassword.current")
            }
            Section {
                SecureField("New master password", text: $new)
                    .accessibilityIdentifier("changePassword.new")
                SecureField("Confirm new master password", text: $confirmation)
                    .accessibilityIdentifier("changePassword.confirmation")
            } footer: {
                Text("At least \(VaultSession.minimumPasswordLength) characters. Your other devices will ask for the new password next time they need it. Your recovery key keeps working.")
            }
            if !confirmation.isEmpty && new != confirmation {
                Text("The new passwords don't match.").foregroundStyle(.orange)
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Change Password")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Change") { Task { await submit() } }
                    .disabled(!canSubmit)
            }
        }
    }

    private func submit() async {
        isWorking = true
        error = await model.changePassword(current: current, new: new)
        isWorking = false
        if error == nil { dismiss() }
    }
}

/// Asks for the master password before an action that issues a new recovery key.
struct ConfirmWithPasswordView: View {
    let title: LocalizedStringKey
    let explanation: LocalizedStringKey
    let actionLabel: LocalizedStringKey
    let action: @MainActor (String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                SecureField("Master password", text: $password)
            } footer: {
                Text(explanation)
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(actionLabel) { Task { await submit() } }
                    .disabled(password.isEmpty || isWorking)
            }
        }
    }

    private func submit() async {
        isWorking = true
        error = await action(password)
        isWorking = false
        if error == nil { dismiss() }
    }
}
