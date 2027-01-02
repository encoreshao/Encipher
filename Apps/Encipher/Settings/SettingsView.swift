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

    var symbol: String {
        switch self {
        case .system: "desktopcomputer"
        case .light: "sun.max"
        case .dark: "moon"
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

/// The groups of settings, shown as tabs on the Mac and as a list on iPhone.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case security = "Security"
    case data = "Import & Backup"
    case sync = "iCloud Sync"
    #if os(macOS)
    case browsers = "Browsers"
    #endif
    case version = "Version"

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .security: String(localized: "Security")
        case .data: String(localized: "Import & Backup")
        case .sync: String(localized: "iCloud Sync")
        #if os(macOS)
        case .browsers: String(localized: "Browsers")
        #endif
        case .version: String(localized: "Version")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .security: "lock.shield.fill"
        case .data: "externaldrive.fill"
        case .sync: "icloud.fill"
        #if os(macOS)
        case .browsers: "puzzlepiece.extension.fill"
        #endif
        case .version: "arrow.down.circle.fill"
        }
    }

    /// Whether the section's name or one of its settings contains `query`.
    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return ([title] + keywords).contains { $0.localizedStandardContains(query) }
    }

    private var keywords: [String] {
        switch self {
        case .general:
            [String(localized: "Theme"), String(localized: "Language"), String(localized: "Face ID or Touch ID"),
             String(localized: "Lock after"), String(localized: "Quick Access"), String(localized: "Keyboard shortcut"),
             String(localized: "Show in menu bar"), String(localized: "Show website icons")]
        case .security:
            [String(localized: "Change Master Password"), String(localized: "Create New Recovery Key"), String(localized: "Rotate Vault Key"), String(localized: "Check for breached passwords")]
        case .data:
            [String(localized: "Import Passwords"), String(localized: "Export Encrypted Backup"), String(localized: "Export Unencrypted CSV"), String(localized: "Restore from Backup")]
        case .sync:
            [String(localized: "Status")]
        #if os(macOS)
        case .browsers:
            [String(localized: "Chrome"), String(localized: "Browser extension"), String(localized: "Disconnect")]
        #endif
        case .version:
            [String(localized: "Check for updates automatically")]
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .security: .blue
        case .data: .orange
        case .sync: .cyan
        #if os(macOS)
        case .browsers: .purple
        #endif
        case .version: .green
        }
    }

    @ViewBuilder
    var page: some View {
        switch self {
        case .general: GeneralSettings()
        case .security: SecuritySettings()
        case .data: DataSettings()
        case .sync: SyncSettings()
        #if os(macOS)
        case .browsers: BrowsersSettings()
        #endif
        case .version: VersionSettings()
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

/// Mac: the Settings window, with the sections in a searchable sidebar.
struct MacSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var sections: [SettingsSection] {
        SettingsSection.allCases.filter { $0.matches(query) }
    }

    private var selection: SettingsSection? { model.settingsSection }

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    SidebarHeader()
                    ForEach(sections) { section in
                        SidebarRow(section: section, isSelected: section == selection) { model.settingsSection = section }
                    }
                }
                .padding(.horizontal, 12)
            }
            .searchable(text: $query, placement: .sidebar, prompt: Text("Search"))
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
            .background(Theme.sidebar)
            .frame(minWidth: 240)
            .navigationSplitViewColumnWidth(min: 250, ideal: 250, max: 300)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            NavigationStack { (selection ?? .general).page }
                .id(selection)
        }
        .frame(width: 900, height: 660)
        .preferredColorScheme(appearance.colorScheme)
        .onChange(of: query) {
            if let first = sections.first, !sections.contains(where: { $0 == selection }) {
                model.settingsSection = first
            }
        }
        // A new recovery key is shown in the main window; close Settings so it isn't hidden.
        .onChange(of: model.pendingRecoveryKey) { _, key in
            if key != nil { dismiss() }
        }
    }
}

private struct SidebarHeader: View {
    var body: some View {
        VStack(spacing: 6) {
            BrandMark()
                .frame(width: 52, height: 52)
            Text(verbatim: "Encipher")
                .font(.serif(22))
            Text(verbatim: UpdateChecker.currentVersion)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 20)
    }
}

private struct SidebarRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol.replacingOccurrences(of: ".fill", with: ""))
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(section.title)
                    .font(.system(size: 14))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isSelected ? Theme.selection : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task { await model.lock() }
        } label: {
            Label("Lock Encipher", systemImage: "lock")
                .font(.system(size: 14))
                .foregroundStyle(Theme.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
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
        SettingsPage("General", subtitle: "Appearance, unlocking and Quick Access") {
            SettingsGroup("Appearance") {
                SettingsItem("Theme") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Label(option.title, systemImage: option.symbol)
                                .labelStyle(.iconOnly)
                                .help(option.title)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                LanguageSetting()
            }

            SettingsGroup("Unlock") {
                if model.availableBiometry != .none {
                    SettingsItem(
                        "Unlock with \(model.availableBiometry.displayName)",
                        description: (model.isBiometryLocked ? model.biometryLockedMessage : model.biometricStatus.passwordNotice).map { Text($0) } ?? Text("Your master password is still needed after a restart, at least every 14 days, and when the enrolled faces or fingerprints change. Encipher also locks when the screen locks.")
                    ) {
                        Toggle(
                            "Unlock with \(model.availableBiometry.displayName)",
                            isOn: Binding(
                                get: { model.biometricStatus != .disabled && model.biometricStatus != .unavailable },
                                set: { enabled in Task { await setBiometrics(enabled) } }
                            )
                        )
                        .toggleStyle(.switch)
                        .disabled(isWorking || model.phase != .unlocked)
                    }
                } else if VaultEnvironment.keychainAccessGroup != nil {
                    SettingsItem("Face ID or Touch ID") {
                        Text("Not set up on this device").foregroundStyle(.secondary)
                    }
                }
                SettingsItem("Lock after") {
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
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .task { await model.refreshBiometricStatus() }

            #if os(macOS)
            SettingsGroup("Quick Access") {
                SettingsItem("Show in menu bar") {
                    Toggle("Show in menu bar", isOn: $showsMenuBarExtra)
                        .toggleStyle(.switch)
                }
                SettingsItem(
                    "Keyboard shortcut",
                    description: model.quickAccessShortcutUnavailable
                        ? Text("Another app already uses this shortcut. Choose a different one.").foregroundStyle(.orange)
                        : Text("Search and copy logins from any app without opening the main window.")
                ) {
                    Picker("Keyboard shortcut", selection: Binding(
                        get: { model.quickAccessShortcut },
                        set: { model.setQuickAccessShortcut($0) }
                    )) {
                        ForEach(QuickAccessShortcut.allCases) { Text($0.label).tag($0) }
                    }
                }
            }
            #endif

            SettingsGroup("Website Icons") {
                SettingsItem(
                    "Show website icons",
                    description: Text("Icons are downloaded directly from each website, never through another service, and kept encrypted on this device. Turning this off deletes them.")
                ) {
                    Toggle("Show website icons", isOn: Binding(
                        get: { model.websiteIcons.isEnabled },
                        set: { model.websiteIcons.isEnabled = $0 }
                    ))
                    .toggleStyle(.switch)
                }
            }
        }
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
        SettingsPage("Security", subtitle: "Your master password and recovery key") {
            SettingsGroup("Master Password") {
                SettingsPageLink("Change Master Password", detail: "Your other devices will ask for the new one", symbol: "key") {
                    ChangePasswordView()
                }
            }

            SettingsGroup("Password Health") {
                SettingsItem(
                    "Check for breached passwords",
                    description: Text("Looks your passwords up in Have I Been Pwned about once a week. Only the first 5 characters of a scrambled form (a hash) of each password are sent, never the password.")
                ) {
                    Toggle("Check for breached passwords", isOn: Binding(
                        get: { model.breachChecker.isEnabled },
                        set: { enabled in Task { await model.setChecksBreaches(enabled) } }
                    ))
                    .toggleStyle(.switch)
                }
            }

            SettingsGroup("Recovery") {
                SettingsPageLink("Create New Recovery Key", detail: "The old key stops working", symbol: "doc.text") {
                    ConfirmWithPasswordView(
                        title: "New Recovery Key",
                        explanation: "Your current recovery key will stop working. Write down the new one when it appears.",
                        actionLabel: "Create"
                    ) { await model.regenerateRecoveryKey(password: $0) }
                }
                SettingsPageLink("Rotate Vault Key", detail: "If a device or your password may be exposed", symbol: "arrow.triangle.2.circlepath") {
                    ConfirmWithPasswordView(
                        title: "Rotate Vault Key",
                        explanation: "Re-encrypts every item with a new key and issues a new recovery key. Your other devices will ask for the master password.",
                        actionLabel: "Rotate"
                    ) { await model.rotateVaultKey(password: $0) }
                }
            } footer: {
                Text("Rotating re-encrypts every item, gives you a new recovery key, and signs your other devices out until they enter the master password.")
            }
        }
        .disabled(model.phase != .unlocked)
    }
}

private struct DataSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsPage("Import & Backup", subtitle: "Bring passwords in and keep encrypted backups") {
            SettingsGroup("Import") {
                SettingsPageLink("Import Passwords", detail: "From Chrome, Safari, Firefox, Bitwarden or 1Password", symbol: "square.and.arrow.down") {
                    ImportView()
                }
            }

            SettingsGroup("Backup") {
                SettingsPageLink("Export Encrypted Backup", detail: "Protected by its own password", symbol: "lock.doc") {
                    ExportBackupView()
                }
                SettingsPageLink("Export Unencrypted CSV", detail: "For moving to another app", symbol: "tablecells") {
                    ExportCSVView()
                }
                SettingsPageLink("Restore from Backup", detail: "Adds items that aren't already in your vault", symbol: "clock.arrow.circlepath") {
                    RestoreBackupView()
                }
            } footer: {
                Text("The backup format is documented, so a backup can be opened even without Encipher.")
            }
        }
        .disabled(model.phase != .unlocked)
    }
}

private struct SyncSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsPage("iCloud Sync", subtitle: "Keep your vault up to date on every device") {
            SettingsGroup("iCloud Sync") {
                SettingsItem("Status", description: Text(model.syncDescription)) {
                    if model.syncStatus == .accountChanged {
                        Button("Sync with This Account") { Task { await model.syncWithCurrentAccount() } }
                    }
                }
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
        SettingsItem(
            "Language",
            description: changed ? Text("The new language applies the next time you open Encipher.") : nil
        ) {
            Picker("Language", selection: $selection) {
                Text("System").tag("")
                ForEach(Self.supported, id: \.self) { code in
                    Text(verbatim: Locale(identifier: code).localizedString(forIdentifier: code)?.localizedCapitalized ?? code).tag(code)
                }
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
