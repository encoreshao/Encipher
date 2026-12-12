#if os(macOS)
import AppKit

@MainActor
enum BrowserSetup {
    private static let offeredKey = "browserSetupOffered"

    static var isChromeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
    }

    static func connectChrome() {
        NSApp.unhide(nil)
        NSApp.activate()
        if BrowserHostInstaller.isInstalled { BrowserHostInstaller.refresh() } else { install() }
    }

    static func offerAfterOnboarding() {
        guard !UserDefaults.standard.bool(forKey: offeredKey), isChromeInstalled, !BrowserHostInstaller.isInstalled else { return }
        UserDefaults.standard.set(true, forKey: offeredKey)
        let alert = NSAlert()
        alert.messageText = String(localized: "Use Encipher in Chrome?")
        alert.informativeText = String(localized: "Fill passwords in Chrome from Encipher. After this, add the Encipher extension to Chrome.")
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.addButton(withTitle: String(localized: "Set Up…"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        install()
    }

    private static func install() {
        guard let message = BrowserHostInstaller.install() else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
    }
}
#endif
