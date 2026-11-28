import EncipherCrypto
import EncipherModels
import Foundation
import GRDB

struct HeaderRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "vaultHeader"

    var vaultID: String
    var header: Data
    var ckSystemFields: Data?
    /// The last trusted header, kept while a newer remote one is still unverified.
    var previousHeader: Data? = nil
}

struct LocalStateRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "localState"

    var key: String
    var value: String
}

struct ItemRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "item"

    var itemID: String
    var vaultID: String
    var keyVersion: Int
    var formatVersion: Int
    var payload: Data
    var isDeleted: Bool
    var deletedAt: Date?
    var ckSystemFields: Data?

    init(_ record: EncryptedItemRecord, deletedAt: Date?) {
        itemID = record.itemID.uuidString
        vaultID = record.vaultID.uuidString
        keyVersion = record.keyVersion
        formatVersion = record.formatVersion
        payload = record.payload
        isDeleted = record.isDeleted
        self.deletedAt = deletedAt
        ckSystemFields = record.ckSystemFields
    }

    func toRecord() throws -> EncryptedItemRecord {
        guard let itemUUID = UUID(uuidString: itemID), let vaultUUID = UUID(uuidString: vaultID) else {
            throw StorageError.corruptRow(itemID)
        }
        return EncryptedItemRecord(
            itemID: itemUUID,
            vaultID: vaultUUID,
            keyVersion: keyVersion,
            formatVersion: formatVersion,
            payload: payload,
            isDeleted: isDeleted,
            ckSystemFields: ckSystemFields
        )
    }
}

struct ConflictRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "itemConflict"

    var itemID: String
    var vaultID: String
    var keyVersion: Int
    var formatVersion: Int
    var payload: Data
    var isDeleted: Bool
    var ckSystemFields: Data?

    init(_ record: EncryptedItemRecord) {
        itemID = record.itemID.uuidString
        vaultID = record.vaultID.uuidString
        keyVersion = record.keyVersion
        formatVersion = record.formatVersion
        payload = record.payload
        isDeleted = record.isDeleted
        ckSystemFields = record.ckSystemFields
    }

    func toRecord() throws -> EncryptedItemRecord {
        guard let itemUUID = UUID(uuidString: itemID), let vaultUUID = UUID(uuidString: vaultID) else {
            throw StorageError.corruptRow(itemID)
        }
        return EncryptedItemRecord(
            itemID: itemUUID, vaultID: vaultUUID, keyVersion: keyVersion, formatVersion: formatVersion,
            payload: payload, isDeleted: isDeleted, ckSystemFields: ckSystemFields
        )
    }
}

struct PendingChangeRow: Codable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pendingChange"

    var id: Int64?
    var vaultID: String
    var kind: String
    var recordID: String
    var enqueuedAt: Date

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

struct SyncStateRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "syncState"

    var id: Int
    var data: Data
}
