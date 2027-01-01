import EncipherCrypto
import EncipherModels
import Foundation
import GRDB

/// What a device needs to carry its own changes over when another device rotates the vault key.
extension VaultDatabase {
    static func retiredHeaderPrefix(_ vaultID: String) -> String { "retiredHeader/\(vaultID)/" }
    static func unsentEditPrefix(_ vaultID: String) -> String { "unsentEdit/\(vaultID)/" }

    private static func unsentEditKey(_ record: EncryptedItemRecord) -> String {
        unsentEditPrefix(record.vaultID.uuidString) + "\(record.itemID.uuidString)/\(record.keyVersion)"
    }

    /// Headers replaced by a key rotation made elsewhere, oldest first. They open what this device sealed with the old key.
    public func retiredHeaders(vaultID: UUID) throws -> [VaultHeader] {
        try localValues(prefix: Self.retiredHeaderPrefix(vaultID.uuidString), as: VaultHeader.self)
            .sorted { $0.keyVersion < $1.keyVersion }
    }

    public func removeRetiredHeader(_ header: VaultHeader) throws {
        try writer.write { db in
            _ = try LocalStateRow.deleteOne(db, key: Self.retiredHeaderPrefix(header.vaultID.uuidString) + String(header.keyVersion))
        }
    }

    /// Unsent edits set aside because the old key couldn't be opened with the credentials entered so far.
    public func unsentEdits(vaultID: UUID) throws -> [EncryptedItemRecord] {
        try localValues(prefix: Self.unsentEditPrefix(vaultID.uuidString), as: EncryptedItemRecord.self)
    }

    /// Takes an unsent edit out of the vault's items so the synced version can be used meanwhile.
    public func setAsideUnsentEdit(_ record: EncryptedItemRecord) throws {
        let value = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        try writer.write { db in
            let id = record.itemID.uuidString
            try LocalStateRow(key: Self.unsentEditKey(record), value: value).save(db)
            _ = try ItemRow.deleteOne(db, key: id)
            try PendingChangeRow.filter(Column("recordID") == id).deleteAll(db)
        }
    }

    /// Puts a re-sealed edit back as an unsent change. The version in use is parked as its conflict, so the two merge.
    public func restoreUnsentEdit(_ edit: EncryptedItemRecord, resealed record: EncryptedItemRecord, now: Date = Date()) throws {
        try writer.write { db in
            let id = record.itemID.uuidString
            let current = try ItemRow.fetchOne(db, key: id)
            if let current { try ConflictRow(current.toRecord()).save(db) }
            var row = ItemRow(record, deletedAt: nil)
            row.ckSystemFields = current?.ckSystemFields
            try row.save(db)
            try Self.enqueue(db, vaultID: record.vaultID, kind: .item, recordID: record.itemID, now: now)
            _ = try LocalStateRow.deleteOne(db, key: Self.unsentEditKey(edit))
        }
    }

    public func removeUnsentEdits(vaultID: UUID) throws {
        try writer.write { db in
            try Self.removeLocalValues(db, prefix: Self.unsentEditPrefix(vaultID.uuidString))
        }
    }

    /// Replaces an item's ciphertext with the same content under the new key. Without an unsent
    /// edit it is queued as `.reseal`, which never outranks a change made on another device.
    public func reseal(_ record: EncryptedItemRecord, now: Date = Date()) throws {
        try writer.write { db in
            let id = record.itemID.uuidString
            guard let existing = try ItemRow.fetchOne(db, key: id) else { return }
            var row = ItemRow(record, deletedAt: existing.deletedAt)
            row.ckSystemFields = existing.ckSystemFields
            try row.save(db)
            let isPending = try PendingChangeRow
                .filter(Column("kind") == PendingChangeKind.item.rawValue && Column("recordID") == id)
                .fetchCount(db) > 0
            if !isPending {
                try Self.enqueue(db, vaultID: record.vaultID, kind: .reseal, recordID: record.itemID, now: now)
            }
        }
    }

    static func retire(_ db: Database, _ row: HeaderRow, replacedBy header: VaultHeader) throws {
        let old = try JSONDecoder().decode(VaultHeader.self, from: row.header)
        guard old.keyVersion < header.keyVersion else { return }
        // First one wins: a forged header must not displace the one this device trusted.
        let key = retiredHeaderPrefix(row.vaultID) + String(old.keyVersion)
        guard try !LocalStateRow.exists(db, key: key) else { return }
        try LocalStateRow(key: key, value: String(decoding: row.header, as: UTF8.self)).save(db)
    }

    static func removeLocalValues(_ db: Database, prefix: String) throws {
        for row in try LocalStateRow.fetchAll(db) where row.key.hasPrefix(prefix) {
            try row.delete(db)
        }
    }

    private func localValues<Value: Decodable>(prefix: String, as type: Value.Type) throws -> [Value] {
        try writer.read { db in
            try LocalStateRow.fetchAll(db)
                .filter { $0.key.hasPrefix(prefix) }
                .map { try JSONDecoder().decode(type, from: Data($0.value.utf8)) }
        }
    }
}
