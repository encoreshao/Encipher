#if os(macOS)
import AppKit
import EncipherBridge

extension AppModel: BridgeVault {
    var isUnlocked: Bool { phase == .unlocked }

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func requestUnlock() {
        Task {
            _ = await unlockWithBiometrics()
            guard !isUnlocked else { return }
            NSApp.activate()
            // Reopening our own bundle makes SwiftUI create the main window if it was closed.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    func lock() {
        Task { await lock() }
    }

    func allLogins() async -> [BridgeVaultItem] {
        await browserLogins()
    }

    func search(_ query: String) async -> [BridgeVaultItem] {
        let byID = Dictionary(uniqueKeysWithValues: await browserLogins().map { ($0.item.id, $0) })
        return await quickSearch(query).compactMap { byID[$0.id] }
    }

    func confirmFill(title: String, savedFor: String, on origin: String) async -> Bool {
        BrowserBridgeDialogs.confirmFill(title: title, savedFor: savedFor, on: origin)
    }

    func copySecret(_ value: String, itemID: UUID) {
        copy(value, notice: String(localized: "Copied for your browser"), from: itemID)
    }
}
#endif
