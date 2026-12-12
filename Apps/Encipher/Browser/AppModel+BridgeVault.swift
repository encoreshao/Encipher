#if os(macOS)
import AppKit
import EncipherBridge
import EncipherModels
import EncipherUtilities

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

    func vaultSummaries() -> [BridgeVaultSummary] {
        vaults.map { BridgeVaultSummary(vaultID: $0.id, name: $0.name, colorIndex: $0.colorIndex, isCurrent: $0.id == currentVault?.id) }
    }

    func saveLogin(_ login: Login, title: String, inVault: UUID?) async throws -> UUID {
        let item = VaultItem(title: title, content: .login(login))
        if let message = await save(item, inVault: inVault) { throw BridgeSaveError(message: message) }
        return item.id
    }

    func updatePassword(itemID: UUID, password: String) async throws {
        guard var item = await browserLogins().first(where: { $0.item.id == itemID })?.item, case .login(var login) = item.content else {
            throw BridgeSaveError(message: "Item not found")
        }
        login.password = password
        item.content = .login(login)
        if let message = await save(item) { throw BridgeSaveError(message: message) }
    }

    func generatePassword() async throws -> String {
        let password = try PasswordGenerator.characters(CharacterOptions()).value
        await recordGeneratedPassword(password)
        return password
    }

    func isNeverSave(_ domain: String) async -> Bool {
        await neverSaveDomains().contains(domain)
    }

    func addNeverSave(_ domain: String) async throws {
        try await addNeverSaveDomain(domain)
    }
}

private struct BridgeSaveError: Error {
    let message: String
}
#endif
