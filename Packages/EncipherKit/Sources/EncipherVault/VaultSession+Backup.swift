import EncipherCrypto
import EncipherModels
import Foundation

extension VaultSession {
    /// Exports one vault's readable items, or every vault when `vaultID` is nil, encrypted with
    /// `backupPassword`. Requires the master password: an unattended unlocked device must not be
    /// enough to walk off with everything.
    public func exportBackup(masterPassword: String, backupPassword: String, vaultID: UUID? = nil, now: Date = Date()) throws -> Data {
        let session = try requireUnlocked()
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: masterPassword), policy: kdfPolicy)
        try Self.checkStrength(backupPassword)
        let contents: VaultBackup.Contents = if let vaultID {
            .items(try items(inVault: vaultID))
        } else {
            .vaults(try vaults().map { vault in
                VaultBackup.Vault(
                    profile: VaultProfile(
                        vaultID: vault.id, name: vault.name, colorIndex: vault.colorIndex, website: vault.website,
                        logoURL: vault.logoURL, sortOrder: vault.sortOrder, key: nil
                    ),
                    isMain: vault.isMain,
                    items: try items(inVault: vault.id)
                )
            })
        }
        return try VaultBackup.export(contents, password: backupPassword, kdfParams: makeKDFParams(), policy: kdfPolicy, now: now)
    }

    /// Every live item, or one vault's, for an unencrypted export. Requires the master password, like `exportBackup`.
    public func itemsForExport(masterPassword: String, vaultID: UUID? = nil) throws -> [VaultItem] {
        let session = try requireUnlocked()
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: masterPassword), policy: kdfPolicy)
        return try vaultID.map(items(inVault:)) ?? items()
    }

    /// Restores a backup like an import: nothing existing is overwritten. One vault's items go into
    /// `vaultID` (the main vault by default); a backup of every vault restores each into its own.
    @discardableResult
    public func restoreBackup(_ data: Data, password: String, intoVault vaultID: UUID? = nil, now: Date = Date()) throws -> ImportSummary {
        switch try VaultBackup.decrypt(data, password: password, policy: kdfPolicy) {
        case .items(let items):
            return try importItems(items, intoVault: vaultID, now: now)
        case .vaults(let vaults):
            var imported = 0
            var duplicates = 0
            for (vault, target) in try restoreTargets(for: vaults, now: now) {
                let summary = try importItems(vault.items, intoVault: target, now: now)
                imported += summary.imported
                duplicates += summary.duplicates
            }
            return ImportSummary(imported: imported, duplicates: duplicates)
        }
    }

    private func restoreTargets(for backup: [VaultBackup.Vault], now: Date) throws -> [(VaultBackup.Vault, UUID)] {
        let session = try requireUnlocked()
        let mainID = session.header.vaultID
        let backupIDs = Set(backup.map(\.profile.vaultID))
        let existing = try vaults().filter { !$0.isMain }
        // A vault that has its own match by ID is not up for a match by name.
        var unclaimed = existing.filter { !backupIDs.contains($0.id) }

        return try backup.map { vault in
            let saved = vault.profile
            if vault.isMain {
                if profile(for: mainID, in: session) == nil { try restoreProfile(saved, to: mainID, now: now) }
                return (vault, mainID)
            }
            if existing.contains(where: { $0.id == saved.vaultID }) { return (vault, saved.vaultID) }
            if let index = unclaimed.firstIndex(where: { $0.name == saved.name }) {
                return (vault, unclaimed.remove(at: index).id)
            }
            let created = try addVault(named: saved.name, colorIndex: 0, now: now)
            try restoreProfile(saved, to: created, now: now)
            return (vault, created)
        }
    }

    private func restoreProfile(_ saved: VaultProfile, to vaultID: UUID, now: Date) throws {
        try updateProfile(of: vaultID, now: now) {
            $0.name = saved.name
            $0.colorIndex = max(0, saved.colorIndex)
            $0.website = saved.website
            $0.logoURL = saved.logoURL
            $0.sortOrder = saved.sortOrder
        }
    }
}
