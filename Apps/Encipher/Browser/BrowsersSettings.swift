#if os(macOS)
import SwiftUI

struct BrowsersSettings: View {
    @State private var isInstalled = BrowserHostInstaller.isInstalled
    @State private var pairings = BrowserPairings.all()
    @State private var error: String?

    var body: some View {
        SettingsPage("Browsers", subtitle: "Fill passwords in Chrome with the Encipher extension") {
            SettingsGroup("Chrome") {
                SettingsItem(
                    "Connection",
                    description: isInstalled
                        ? Text("Chrome can reach Encipher. Add the Encipher extension to Chrome, then open it to pair.")
                        : Text("Allow access to Chrome's folder so the extension can reach Encipher.")
                ) {
                    Button(isInstalled ? "Set Up Again…" : "Set Up…") {
                        error = BrowserHostInstaller.install()
                        isInstalled = BrowserHostInstaller.isInstalled
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            SettingsGroup("Connected Browsers") {
                if pairings.isEmpty {
                    Text("No browsers connected yet.").foregroundStyle(.secondary)
                }
                ForEach(pairings) { pairing in
                    SettingsItem(LocalizedStringKey(pairing.browser), description: Text(detail(for: pairing))) {
                        Button("Disconnect", role: .destructive) {
                            error = BrowserPairings.remove(id: pairing.id) ? nil : String(localized: "Couldn't disconnect this browser.")
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BrowserPairings.didChange)) { _ in
            pairings = BrowserPairings.all()
        }
    }

    private func detail(for pairing: BrowserPairing) -> String {
        if let lastUsed = pairing.lastUsedAt {
            String(localized: "Last used \(lastUsed.formatted(.relative(presentation: .named)))")
        } else {
            String(localized: "Connected \(pairing.connectedAt.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}
#endif
