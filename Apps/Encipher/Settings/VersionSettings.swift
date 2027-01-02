import SwiftUI

struct VersionSettings: View {
    @Environment(AppModel.self) private var model

    private var statusText: Text? {
        let updates = model.updates
        return switch updates.status {
        case .checking: Text("Checking for updates…")
        case .failed: Text("Couldn't check for updates. Try again later.")
        case .notListed: Text("Encipher wasn't found on the App Store.")
        case .idle, .finished:
            if let release = updates.available {
                Text("Encipher \(release.version) is available.")
            } else {
                updates.status == .finished ? Text("You have the latest version.") : nil
            }
        }
    }

    var body: some View {
        SettingsPage("Version", subtitle: "The version you have, and newer ones") {
            SettingsGroup("Version") {
                SettingsItem("Encipher \(UpdateChecker.currentVersion)", description: statusText) {
                    Button("Check Now") { Task { await model.updates.check() } }
                        .disabled(model.updates.status == .checking)
                }
                if let release = model.updates.available {
                    Link("Open App Store", destination: release.page)
                }
            }

            SettingsGroup("Updates") {
                SettingsItem(
                    "Check for updates automatically",
                    description: Text("Asks the App Store about once a day while Encipher is in use. Nothing about you or your vault is sent.")
                ) {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { model.updates.isAutomatic },
                        set: { enabled in Task { await model.updates.setAutomatic(enabled) } }
                    ))
                    .toggleStyle(.switch)
                }
            } footer: {
                Text("To install updates automatically, turn on automatic updates in the App Store settings of your device.")
            }
        }
    }
}

#if os(macOS)
struct CheckForUpdatesButton: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Check for Updates…") {
            model.settingsSection = .version
            openSettings()
            NSApp.activate()
            Task { await model.updates.check() }
        }
    }
}
#endif
