import EncipherCrypto
import EncipherVault
import SwiftUI

struct SettingsView: View {
    static let showMenuBarExtraKey = "showMenuBarExtra"

    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsView.showMenuBarExtraKey) private var showsMenuBarExtra = true
    #endif
    @State private var error: String?
    @State private var isWorking = false

    private var isUnlocked: Bool { model.phase == .unlocked }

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
                    .disabled(isWorking || !isUnlocked)
                }
                if let notice = model.biometricStatus.passwordNotice {
                    Text(notice)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Picker("Lock after", selection: Binding(
                    get: { model.autoLockSeconds },
                    set: { model.setAutoLock(seconds: $0) }
                )) {
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                    Text("Never").tag(0)
                }
            } header: {
                Text("Unlock")
            } footer: {
                Text("Your master password is still needed after a restart, at least every 14 days, and whenever the Face ID or fingerprints on this device change. The vault also locks when the screen locks.")
            }

            Section {
                NavigationLink("Change Master Password") { ChangePasswordView() }
                NavigationLink("Create New Recovery Key") {
                    ConfirmWithPasswordView(
                        title: "New Recovery Key",
                        explanation: "Your current recovery key will stop working. Write down the new one when it appears.",
                        actionLabel: "Create"
                    ) { await model.regenerateRecoveryKey(password: $0) }
                }
                NavigationLink("Rotate Vault Key") {
                    ConfirmWithPasswordView(
                        title: "Rotate Vault Key",
                        explanation: "Re-encrypts every item with a new key and issues a new recovery key. Your other devices will ask for the master password.",
                        actionLabel: "Rotate"
                    ) { await model.rotateVaultKey(password: $0) }
                }
            } header: {
                Text("Master Password & Recovery")
            } footer: {
                Text("Rotate the vault key if your master password or a device may have been exposed. Every item is re-encrypted, you get a new recovery key, and your other devices must unlock with the master password again.")
            }
            .disabled(!isUnlocked)

            #if os(macOS)
            Section {
                Toggle("Show in menu bar", isOn: $showsMenuBarExtra)
                Picker("Keyboard shortcut", selection: Binding(
                    get: { model.quickAccessShortcut },
                    set: { model.setQuickAccessShortcut($0) }
                )) {
                    ForEach(QuickAccessShortcut.allCases) { Text($0.label).tag($0) }
                }
                if model.quickAccessShortcutUnavailable {
                    Text("Another app already uses this shortcut. Choose a different one.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Quick Access")
            } footer: {
                Text("Search and copy logins from any app without opening the main window.")
            }
            #endif

            Section {
                Toggle("Show website icons", isOn: Binding(
                    get: { model.websiteIcons.isEnabled },
                    set: { model.websiteIcons.isEnabled = $0 }
                ))
            } header: {
                Text("Website Icons")
            } footer: {
                Text("Encipher downloads each icon directly from the website, never through another service, and keeps it encrypted on this device. Turning this off deletes the saved icons.")
            }

            Section {
                NavigationLink("Import Passwords") { ImportView() }
                    .disabled(!isUnlocked)
            } header: {
                Text("Import")
            } footer: {
                Text("Bring in logins from Chrome, Safari, Firefox, Bitwarden or 1Password.")
            }

            Section {
                NavigationLink("Export Encrypted Backup") { ExportBackupView() }
                NavigationLink("Restore from Backup") { RestoreBackupView() }
            } header: {
                Text("Backup")
            } footer: {
                Text("A backup file is encrypted with its own password. Its format is documented, so it can be opened even without Encipher.")
            }
            .disabled(!isUnlocked)

            Section {
                LabeledContent("Status", value: model.syncDescription)
                if model.unverifiedRemoteChangeCount > 0 {
                    Label(
                        "\(model.unverifiedRemoteChangeCount) change(s) from iCloud couldn't be verified and were not applied.",
                        systemImage: "exclamationmark.shield"
                    )
                    .foregroundStyle(.orange)
                }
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
        #if os(macOS)
        // A new recovery key is shown in the main window; close the Settings window.
        .onChange(of: model.pendingRecoveryKey) { _, key in
            if key != nil { dismiss() }
        }
        #endif
    }

    private func setBiometrics(_ enabled: Bool) async {
        isWorking = true
        error = await model.setBiometricsEnabled(enabled)
        isWorking = false
    }
}
