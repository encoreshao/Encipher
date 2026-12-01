import EncipherCrypto
import EncipherVault
import SwiftUI

/// Light, dark, or following the system.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    static let storageKey = "appearance"
    var id: Self { self }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
}

/// The four groups of settings, shown as tabs on the Mac and as a list on iPhone.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case security = "Security"
    case data = "Import & Backup"
    case sync = "iCloud Sync"

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .security: String(localized: "Security")
        case .data: String(localized: "Import & Backup")
        case .sync: String(localized: "iCloud Sync")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .security: "lock.shield.fill"
        case .data: "externaldrive.fill"
        case .sync: "icloud.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .security: .blue
        case .data: .orange
        case .sync: .cyan
        }
    }

    @ViewBuilder
    var page: some View {
        switch self {
        case .general: GeneralSettings()
        case .security: SecuritySettings()
        case .data: DataSettings()
        case .sync: SyncSettings()
        }
    }
}

/// iPhone: a short list of sections, each opening its own page, like the system Settings app.
struct SettingsView: View {
    static let showMenuBarExtraKey = "showMenuBarExtra"

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    BrandMark()
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Encipher")
                            .font(.title3.weight(.semibold))
                        Text("End-to-end encrypted on this device")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(SettingsSection.allCases) { section in
                    NavigationLink {
                        section.page
                    } label: {
                        SettingsSectionLabel(section: section)
                    }
                }
            }
        }
        .navigationTitle("Settings")
    }
}

/// Mac: the Settings window, with a tab per section.
struct MacSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @Environment(\.dismiss) private var dismiss
    @State private var selection = SettingsSection.general

    var body: some View {
        TabView(selection: $selection) {
            ForEach(SettingsSection.allCases) { section in
                NavigationStack { section.page }
                    .tabItem { Label(section.title, systemImage: section.symbol) }
                    .tag(section)
            }
        }
        .frame(width: 560, height: 500)
        .preferredColorScheme(appearance.colorScheme)
        // A new recovery key is shown in the main window; close Settings so it isn't hidden.
        .onChange(of: model.pendingRecoveryKey) { _, key in
            if key != nil { dismiss() }
        }
    }
}

private struct SettingsSectionLabel: View {
    let section: SettingsSection

    var body: some View {
        Label {
            Text(section.title)
        } icon: {
            Image(systemName: section.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(section.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @AppStorage(SettingsView.showMenuBarExtraKey) private var showsMenuBarExtra = true
    #endif
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LanguageSetting()
            }

            Section {
                if model.availableBiometry == .none {
                    if VaultEnvironment.keychainAccessGroup != nil {
                        LabeledContent("Face ID or Touch ID") { Text("Not set up on this device") }
                    }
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
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            } header: {
                Text("Unlock")
            } footer: {
                model.biometricStatus.passwordNotice.map { Text($0) } ?? Text("Your master password is still needed after a restart, at least every 14 days, and when the enrolled faces or fingerprints change. Encipher also locks when the screen locks.")
            }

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
                Text("Icons are downloaded directly from each website, never through another service, and kept encrypted on this device. Turning this off deletes them.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }

    private func setBiometrics(_ enabled: Bool) async {
        isWorking = true
        error = await model.setBiometricsEnabled(enabled)
        isWorking = false
    }
}

private struct SecuritySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ChangePasswordView()
                } label: {
                    SettingsRow(title: "Change Master Password", detail: "Your other devices will ask for the new one", symbol: "key")
                }
            } header: {
                Text("Master Password")
            }

            Section {
                NavigationLink {
                    ConfirmWithPasswordView(
                        title: "New Recovery Key",
                        explanation: "Your current recovery key will stop working. Write down the new one when it appears.",
                        actionLabel: "Create"
                    ) { await model.regenerateRecoveryKey(password: $0) }
                } label: {
                    SettingsRow(title: "Create New Recovery Key", detail: "The old key stops working", symbol: "doc.text")
                }
                NavigationLink {
                    ConfirmWithPasswordView(
                        title: "Rotate Vault Key",
                        explanation: "Re-encrypts every item with a new key and issues a new recovery key. Your other devices will ask for the master password.",
                        actionLabel: "Rotate"
                    ) { await model.rotateVaultKey(password: $0) }
                } label: {
                    SettingsRow(title: "Rotate Vault Key", detail: "If a device or your password may be exposed", symbol: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("Recovery")
            } footer: {
                Text("Rotating re-encrypts every item, gives you a new recovery key, and signs your other devices out until they enter the master password.")
            }
        }
        .formStyle(.grouped)
        .disabled(model.phase != .unlocked)
        .navigationTitle("Security")
    }
}

private struct DataSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ImportView()
                } label: {
                    SettingsRow(title: "Import Passwords", detail: "From Chrome, Safari, Firefox, Bitwarden or 1Password", symbol: "square.and.arrow.down")
                }
            } header: {
                Text("Import")
            }

            Section {
                NavigationLink {
                    ExportBackupView()
                } label: {
                    SettingsRow(title: "Export Encrypted Backup", detail: "Protected by its own password", symbol: "lock.doc")
                }
                NavigationLink {
                    RestoreBackupView()
                } label: {
                    SettingsRow(title: "Restore from Backup", detail: "Adds items that aren't already in your vault", symbol: "clock.arrow.circlepath")
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("The backup format is documented, so a backup can be opened even without Encipher.")
            }
        }
        .formStyle(.grouped)
        .disabled(model.phase != .unlocked)
        .navigationTitle("Import & Backup")
    }
}

private struct SyncSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: model.syncDescription)
                if model.unverifiedRemoteChangeCount > 0 {
                    Label(
                        "\(model.unverifiedRemoteChangeCount) change(s) from iCloud couldn't be verified and were not applied.",
                        systemImage: "exclamationmark.shield"
                    )
                    .foregroundStyle(.orange)
                }
            } footer: {
                Text("Your vault syncs end-to-end encrypted through your private iCloud database. Apple can't read it.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iCloud Sync")
    }
}

/// A setting that opens a page: title, a one-line explanation and an icon.
private struct SettingsRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

/// The app's language. iOS keeps a per-app language in the Settings app; on the Mac the choice is
/// stored as the app's preferred language and applies the next time Encipher opens.
private struct LanguageSetting: View {
    static let supported = ["en", "zh-Hans", "fr", "ja"]

    #if os(macOS)
    /// Only Encipher's own choice, not the system-wide list that `UserDefaults.standard` falls back to.
    @State private var selection = (Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?["AppleLanguages"] as? [String])?.first
        .flatMap { code in LanguageSetting.supported.first { code.hasPrefix($0) } } ?? ""
    @State private var changed = false
    #endif

    var body: some View {
        #if os(macOS)
        Picker("Language", selection: $selection) {
            Text("System").tag("")
            ForEach(Self.supported, id: \.self) { code in
                Text(verbatim: Locale(identifier: code).localizedString(forIdentifier: code)?.localizedCapitalized ?? code).tag(code)
            }
        }
        .onChange(of: selection) { _, code in
            if code.isEmpty {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.set([code], forKey: "AppleLanguages")
            }
            changed = true
        }
        if changed {
            Text("The new language applies the next time you open Encipher.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        #else
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            LabeledContent("Language") {
                Text(verbatim: Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en")?.localizedCapitalized ?? "")
            }
        }
        .foregroundStyle(.primary)
        #endif
    }
}
