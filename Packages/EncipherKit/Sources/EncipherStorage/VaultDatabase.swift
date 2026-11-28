import EncipherCrypto
import EncipherModels
import Foundation
import GRDB

public enum StorageError: Error, Equatable, Sendable {
    case appGroupUnavailable
    case itemNotFound(UUID)
    case corruptRow(String)
}

public enum PendingChangeKind: String, Sendable {
    case header
    case item
}

/// A local change waiting to be handed to CloudKit. Removing by `id` (not by record)
/// means an edit made after the sync engine picked this up stays queued.
public struct PendingChange: Equatable, Sendable {
    public let id: Int64
    public let vaultID: UUID
    public let kind: PendingChangeKind
    public let recordID: UUID
}

public enum RemoteApplyResult: Equatable, Sendable {
    case applied
    /// The local copy has unsent edits; the sync layer must merge instead of overwriting.
    case conflict(local: EncryptedItemRecord)
}

/// Ciphertext-only store shared by the app and the AutoFill extension through the App Group.
public final class VaultDatabase: Sendable {
    public static let appGroupIdentifier = "group.com.ekohe.encipher"

    private let writer: any DatabaseWriter

    public init(url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        // The extension must open the DB while the device is locked after first unlock.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        #endif
        writer = try DatabasePool(path: url.path, configuration: Self.configuration)
        try Self.migrator.migrate(writer)
    }

    private init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    public static func inMemory() throws -> VaultDatabase {
        try VaultDatabase(writer: DatabaseQueue(configuration: configuration))
    }

    public static func defaultURL() throws -> URL {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            throw StorageError.appGroupUnavailable
        }
        return container.appending(path: "Vault/vault.sqlite")
    }

    /// Call when the app moves to the background. iOS kills apps that hold SQLite locks
    /// in a shared container while suspended (0xdead10cc).
    public static func suspend() {
        NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
    }

    public static func resume() {
        NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
    }

    private static var configuration: Configuration {
        var config = Configuration()
        config.observesSuspensionNotifications = true
        return config
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: HeaderRow.databaseTableName) { t in
                t.primaryKey("vaultID", .text)
                t.column("header", .blob).notNull()
                t.column("ckSystemFields", .blob)
            }
            try db.create(table: ItemRow.databaseTableName) { t in
                t.primaryKey("itemID", .text)
                t.column("vaultID", .text).notNull().indexed()
                t.column("keyVersion", .integer).notNull()
                t.column("formatVersion", .integer).notNull()
                t.column("payload", .blob).notNull()
                t.column("isDeleted", .boolean).notNull()
                t.column("deletedAt", .datetime)
                t.column("ckSystemFields", .blob)
            }
            try db.create(table: PendingChangeRow.databaseTableName) { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("vaultID", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("recordID", .text).notNull()
                t.column("enqueuedAt", .datetime).notNull()
                t.uniqueKey(["kind", "recordID"], onConflict: .replace)
            }
            try db.create(table: SyncStateRow.databaseTableName) { t in
                t.primaryKey("id", .integer)
                t.column("data", .blob).notNull()
            }
        }
        return migrator
    }

    // MARK: Headers

    public func saveHeader(_ header: VaultHeader, now: Date = Date()) throws {
        try writer.write { db in
            let existing = try HeaderRow.fetchOne(db, key: header.vaultID.uuidString)
            try HeaderRow(vaultID: header.vaultID.uuidString, header: Self.encode(header), ckSystemFields: existing?.ckSystemFields).save(db)
            try Self.enqueue(db, vaultID: header.vaultID, kind: .header, recordID: header.vaultID, now: now)
        }
    }

    public func applyRemoteHeader(_ header: VaultHeader, ckSystemFields: Data?) throws {
        try writer.write { db in
            try HeaderRow(vaultID: header.vaultID.uuidString, header: Self.encode(header), ckSystemFields: ckSystemFields).save(db)
        }
    }

    public func header(vaultID: UUID) throws -> VaultHeader? {
        try writer.read { db in
            try HeaderRow.fetchOne(db, key: vaultID.uuidString).map { try Self.decode($0.header) }
        }
    }

    public func headers() throws -> [VaultHeader] {
        try writer.read { db in
            try HeaderRow.fetchAll(db).map { try Self.decode($0.header) }
        }
    }

    // MARK: Items

    /// Local create/edit. Keeps the stored CloudKit system fields so the next upload
    /// carries the right change tag, and queues the item for sync.
    public func saveItem(_ record: EncryptedItemRecord, now: Date = Date()) throws {
        try writer.write { db in
            var row = ItemRow(record, deletedAt: record.isDeleted ? now : nil)
            if row.ckSystemFields == nil {
                row.ckSystemFields = try ItemRow.fetchOne(db, key: row.itemID)?.ckSystemFields
            }
            try row.save(db)
            try Self.enqueue(db, vaultID: record.vaultID, kind: .item, recordID: record.itemID, now: now)
        }
    }

    /// Writes a rotated header and every re-encrypted item in one transaction, so a crash
    /// can't leave items sealed with a key the stored header no longer describes.
    public func saveRotation(header: VaultHeader, items: [EncryptedItemRecord], now: Date = Date()) throws {
        try writer.write { db in
            let existing = try HeaderRow.fetchOne(db, key: header.vaultID.uuidString)
            try HeaderRow(vaultID: header.vaultID.uuidString, header: Self.encode(header), ckSystemFields: existing?.ckSystemFields).save(db)
            try Self.enqueue(db, vaultID: header.vaultID, kind: .header, recordID: header.vaultID, now: now)
            for record in items {
                var row = ItemRow(record, deletedAt: nil)
                row.ckSystemFields = try ItemRow.fetchOne(db, key: row.itemID)?.ckSystemFields
                try row.save(db)
                try Self.enqueue(db, vaultID: record.vaultID, kind: .item, recordID: record.itemID, now: now)
            }
        }
    }

    public func deleteItem(itemID: UUID, now: Date = Date()) throws {
        try writer.write { db in
            guard let existing = try ItemRow.fetchOne(db, key: itemID.uuidString) else {
                throw StorageError.itemNotFound(itemID)
            }
            let vaultID = try existing.toRecord().vaultID
            var tombstone = ItemRow(
                .tombstone(itemID: itemID, vaultID: vaultID, keyVersion: existing.keyVersion),
                deletedAt: existing.deletedAt ?? now
            )
            tombstone.ckSystemFields = existing.ckSystemFields
            try tombstone.save(db)
            try Self.enqueue(db, vaultID: vaultID, kind: .item, recordID: itemID, now: now)
        }
    }

    /// Change fetched from another device. Never queued for upload.
    public func applyRemoteItem(_ record: EncryptedItemRecord, now: Date = Date()) throws -> RemoteApplyResult {
        try writer.write { db in
            let isPending = try PendingChangeRow
                .filter(Column("kind") == PendingChangeKind.item.rawValue && Column("recordID") == record.itemID.uuidString)
                .fetchCount(db) > 0
            if isPending, let local = try ItemRow.fetchOne(db, key: record.itemID.uuidString) {
                return .conflict(local: try local.toRecord())
            }
            let existingDeletedAt = try ItemRow.fetchOne(db, key: record.itemID.uuidString)?.deletedAt
            try ItemRow(record, deletedAt: record.isDeleted ? (existingDeletedAt ?? now) : nil).save(db)
            return .applied
        }
    }

    /// Store the server's system fields after a successful upload.
    public func updateItemSystemFields(itemID: UUID, ckSystemFields: Data) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE item SET ckSystemFields = ? WHERE itemID = ?",
                arguments: [ckSystemFields, itemID.uuidString]
            )
        }
    }

    public func item(itemID: UUID) throws -> EncryptedItemRecord? {
        try writer.read { db in
            try ItemRow.fetchOne(db, key: itemID.uuidString)?.toRecord()
        }
    }

    public func items(vaultID: UUID, includeDeleted: Bool = false) throws -> [EncryptedItemRecord] {
        try writer.read { db in
            var request = ItemRow.filter(Column("vaultID") == vaultID.uuidString)
            if !includeDeleted {
                request = request.filter(Column("isDeleted") == false)
            }
            return try request.fetchAll(db).map { try $0.toRecord() }
        }
    }

    /// Deletes tombstones older than `cutoff` that are no longer waiting to be uploaded.
    @discardableResult
    public func pruneTombstones(olderThan cutoff: Date) throws -> Int {
        try writer.write { db in
            try db.execute(
                sql: """
                DELETE FROM item
                WHERE isDeleted = 1 AND deletedAt < ?
                  AND itemID NOT IN (SELECT recordID FROM pendingChange WHERE kind = 'item')
                """,
                arguments: [cutoff]
            )
            return db.changesCount
        }
    }

    // MARK: Pending changes

    public func pendingChanges() throws -> [PendingChange] {
        try writer.read { db in
            try PendingChangeRow.order(Column("id")).fetchAll(db).compactMap { row in
                guard let id = row.id,
                      let kind = PendingChangeKind(rawValue: row.kind),
                      let vaultID = UUID(uuidString: row.vaultID),
                      let recordID = UUID(uuidString: row.recordID)
                else { return nil }
                return PendingChange(id: id, vaultID: vaultID, kind: kind, recordID: recordID)
            }
        }
    }

    public func removePendingChanges(_ changes: [PendingChange]) throws {
        try writer.write { db in
            _ = try PendingChangeRow.deleteAll(db, keys: changes.map(\.id))
        }
    }

    // MARK: Sync engine state

    public func loadSyncState() throws -> Data? {
        try writer.read { db in try SyncStateRow.fetchOne(db, key: 1)?.data }
    }

    public func saveSyncState(_ data: Data?) throws {
        try writer.write { db in
            if let data {
                try SyncStateRow(id: 1, data: data).save(db)
            } else {
                _ = try SyncStateRow.deleteOne(db, key: 1)
            }
        }
    }

    // MARK: Helpers

    private static func enqueue(_ db: Database, vaultID: UUID, kind: PendingChangeKind, recordID: UUID, now: Date) throws {
        var row = PendingChangeRow(id: nil, vaultID: vaultID.uuidString, kind: kind.rawValue, recordID: recordID.uuidString, enqueuedAt: now)
        try row.insert(db)
    }

    private static func encode(_ header: VaultHeader) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(header)
    }

    private static func decode(_ data: Data) throws -> VaultHeader {
        try JSONDecoder().decode(VaultHeader.self, from: data)
    }
}
