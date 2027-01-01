import CryptoKit
import EncipherCrypto
import EncipherModels
import Foundation

/// Another device rotated the vault key while this one had changes sealed with the old key.
extension VaultSession {
    /// Re-seals everything this device still holds under an older key. Unsent edits whose old key
    /// `password` doesn't open are set aside, never dropped or overwritten.
    func carryOverOldKeyItems(header: VaultHeader, key: SymmetricKey, password: SecretBytes?, now: Date) throws {
        let vaultID = header.vaultID
        let retired = try database.retiredHeaders(vaultID: vaultID).filter { $0.keyVersion < header.keyVersion }
        guard !retired.isEmpty else { return }
        let unsent = Set(try database.pendingChanges().filter { $0.kind == .item }.map(\.recordID))

        for old in retired {
            let records = try database.items(vaultID: vaultID, includeDeleted: true).filter { $0.keyVersion == old.keyVersion }
            let edits = try database.unsentEdits(vaultID: vaultID).filter { $0.keyVersion == old.keyVersion }
            guard !records.isEmpty || !edits.isEmpty else {
                try database.removeRetiredHeader(old)
                continue
            }
            guard let password, let oldKey = try? VaultKeyring.unlock(old, password: password, policy: kdfPolicy) else {
                for record in records where unsent.contains(record.itemID) && !record.isDeleted {
                    try database.setAsideUnsentEdit(record)
                }
                continue
            }
            for record in records {
                guard let resealed = try reseal(record, from: oldKey, to: key, header: header) else { continue }
                try database.reseal(resealed, now: now)
            }
            // Parked changes go first, so each restored edit merges with the latest synced version.
            if !edits.isEmpty { try applyRemoteChanges(vaultID: vaultID, keyVersion: header.keyVersion, key: key, now: now) }
            for edit in edits {
                guard let resealed = try reseal(edit, from: oldKey, to: key, header: header) else { continue }
                try database.restoreUnsentEdit(edit, resealed: resealed, now: now)
                try applyRemoteChanges(vaultID: vaultID, keyVersion: header.keyVersion, key: key, now: now)
            }
            try database.removeRetiredHeader(old)
        }
    }

    private func reseal(
        _ record: EncryptedItemRecord, from oldKey: SymmetricKey, to key: SymmetricKey, header: VaultHeader
    ) throws -> EncryptedItemRecord? {
        switch try? ItemCodec.openAny(record, vaultKey: oldKey) {
        case .item(let item)?:
            try ItemCodec.seal(item, vaultID: header.vaultID, keyVersion: header.keyVersion, vaultKey: key)
        case .tombstone(let tombstone)?:
            try ItemCodec.sealTombstone(
                itemID: record.itemID, vaultID: header.vaultID, keyVersion: header.keyVersion,
                revision: tombstone.revision, deletedAt: tombstone.deletedAt, vaultKey: key
            )
        case nil:
            nil
        }
    }

    /// Edits made here before a key rotation elsewhere that still need this device's previous master password.
    public func unsentEditCount() throws -> Int {
        try database.unsentEdits(vaultID: requireUnlocked().header.vaultID).count
    }

    public func recoverUnsentEdits(previousPassword: String, now: Date = Date()) throws {
        let session = try requireUnlocked()
        let before = try unsentEditCount()
        try carryOverOldKeyItems(
            header: session.header, key: session.vaultKey, password: SecretBytes(password: previousPassword), now: now
        )
        guard try unsentEditCount() < before else { throw CryptoError.authenticationFailed }
        try reload()
    }

    public func discardUnsentEdits() throws {
        let vaultID = try requireUnlocked().header.vaultID
        try database.removeUnsentEdits(vaultID: vaultID)
        for header in try database.retiredHeaders(vaultID: vaultID) { try database.removeRetiredHeader(header) }
    }
}
