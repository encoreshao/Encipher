import EncipherVault
import SwiftUI

struct ChangePasswordSheet: View {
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
        NavigationStack {
            Form {
                Section {
                    SecureField("Current master password", text: $current)
                }
                Section {
                    SecureField("New master password", text: $new)
                    SecureField("Confirm new master password", text: $confirmation)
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
            .navigationTitle("Change Master Password")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change") { Task { await submit() } }
                        .disabled(!canSubmit)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func submit() async {
        isWorking = true
        error = await model.changePassword(current: current, new: new)
        isWorking = false
        if error == nil { dismiss() }
    }
}

/// Asks for the master password before an action that issues a new recovery key.
struct ConfirmWithPasswordSheet: View {
    let title: String
    let explanation: String
    let actionLabel: String
    let action: @MainActor (String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionLabel) { Task { await submit() } }
                        .disabled(password.isEmpty || isWorking)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 280)
        #endif
    }

    private func submit() async {
        isWorking = true
        error = await action(password)
        isWorking = false
        if error == nil { dismiss() }
    }
}
