import EncipherCrypto
import EncipherModels
import Foundation

extension VaultSession {
    /// Exports every readable item, encrypted with `backupPassword`. Requires the master
    /// password: an unattended unlocked device must not be enough to walk off with everything.
    public func exportBackup(masterPassword: String, backupPassword: String, now: Date = Date()) throws -> Data {
        let session = try requireUnlocked()
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: masterPassword), policy: kdfPolicy)
        try Self.checkStrength(backupPassword)
        return try VaultBackup.export(
            items: try items(),
            password: backupPassword,
            kdfParams: makeKDFParams(),
            policy: kdfPolicy,
            now: now
        )
    }

    /// Every live item, for an unencrypted export. Requires the master password, like `exportBackup`.
    public func itemsForExport(masterPassword: String) throws -> [VaultItem] {
        let session = try requireUnlocked()
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: masterPassword), policy: kdfPolicy)
        return try items()
    }

    /// Restores a backup into a vault (the main one by default). Works like an import: nothing
    /// existing is overwritten.
    @discardableResult
    public func restoreBackup(_ data: Data, password: String, intoVault vaultID: UUID? = nil, now: Date = Date()) throws -> ImportSummary {
        try importItems(VaultBackup.decrypt(data, password: password, policy: kdfPolicy), intoVault: vaultID, now: now)
    }
}
