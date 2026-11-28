import EncipherCrypto
import EncipherVault
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section {
                if model.availableBiometry == .none {
                    Text("Face ID or Touch ID isn't set up on this device.")
                        .foregroundStyle(.secondary)
                } else {
                    Toggle(
                        "Unlock with \(model.availableBiometry.displayName)",
                        isOn: Binding(
                            get: { model.biometricStatus != .disabled && model.biometricStatus != .unavailable },
                            set: { enabled in Task { await setBiometrics(enabled) } }
                        )
                    )
                    .disabled(isWorking || model.phase != .unlocked)
                }
                if let notice = model.biometricStatus.passwordNotice {
                    Text(notice)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Unlock")
            } footer: {
                Text("Your master password is still needed after a restart, at least every 14 days, and whenever the Face ID or fingerprints on this device change.")
            }

            Section {
                LabeledContent("Status", value: model.syncDescription)
            } header: {
                Text("iCloud Sync")
            } footer: {
                Text("Your vault syncs end-to-end encrypted through your private iCloud database. Apple can't read it.")
            }

            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    private func setBiometrics(_ enabled: Bool) async {
        isWorking = true
        error = await model.setBiometricsEnabled(enabled)
        isWorking = false
    }
}
