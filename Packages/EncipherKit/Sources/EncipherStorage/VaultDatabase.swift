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
    /// Unchanged content re-encrypted after a key rotation made elsewhere.
    case reseal
}

/// A local change waiting to be handed to CloudKit. Removing by `id` (not by record)
/// means an edit made after the sync engine picked this up stays queued.
public struct PendingChange: Equatable, Sendable {
    public let id: Int64
    public let vaultID: UUID
    public let kind: PendingChangeKind
    public let recordID: UUID
}

public struct ItemConflict: Equatable, Sendable {
    /// nil if the item no longer exists locally.
    public let local: EncryptedItemRecord?
    public let server: EncryptedItemRecord
}

public enum RemoteApplyResult: Equatable, Sendable {
    case applied
    /// The local copy has unsent edits; the sync layer must merge instead of overwriting.
    case conflict(local: EncryptedItemRecord)
}

/// Ciphertext-only store shared by the app and the AutoFill extension through the App Group.
public final class VaultDatabase: Sendable {
    public static let appGroupIdentifier = "group.com.ekohe.encipher"

    let writer: any DatabaseWriter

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
        try Self.snapshotIfDue(writer, to: directory.appending(path: "Snapshots", directoryHint: .isDirectory), now: Date())
        try Self.migrator.migrate(writer)
    }

    // MARK: Snapshots and moving

    /// How many local snapshots to keep, newest first.
    public static let snapshotLimit = 7
    static let snapshotInterval: TimeInterval = 24 * 60 * 60

    /// Copies the (already encrypted) database before a schema upgrade, and otherwise at most
    /// once a day, so a bad upgrade or bug can always be rolled back. Keeps the newest few.
    static func snapshotIfDue(_ writer: any DatabaseWriter, to directory: URL, now: Date) throws {
        let (hasVault, isUpgrading) = try writer.read { db in
            let hasVault = try db.tableExists(HeaderRow.databaseTableName) && HeaderRow.fetchCount(db) > 0
            return (hasVault, try !migrator.hasCompletedMigrations(db))
        }
        guard hasVault else { return }
        let existing = snapshots(in: directory)
        if !isUpgrading, let latest = existing.first, now.timeIntervalSince(latest.date) < snapshotInterval { return }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path
        )
        #endif
        let destination = try DatabaseQueue(path: directory.appending(path: snapshotName(for: now)).path)
        try writer.backup(to: destination)
        for old in snapshots(in: directory).dropFirst(snapshotLimit) {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    /// Snapshot files, newest first.
    public static func snapshots(in directory: URL) -> [(url: URL, date: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url in
            guard url.pathExtension == "sqlite", let date = snapshotDate(url.deletingPathExtension().lastPathComponent) else { return nil }
            return (url, date)
        }
        .sorted { $0.date > $1.date }
    }

    /// `vault-<unix seconds>.sqlite`: sortable and unambiguous across time zones and locales.
    static func snapshotName(for date: Date) -> String {
        "vault-\(Int(date.timeIntervalSince1970)).sqlite"
    }

    private static func snapshotDate(_ name: String) -> Date? {
        guard name.hasPrefix("vault-"), let seconds = Int(name.dropFirst("vault-".count)) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Moves a vault to a new location by copying it, for when the app's storage location
    /// changes between builds. Never replaces a database that already holds a vault (one created
    /// empty, e.g. by the AutoFill extension, is fine) and leaves the original in place. Returns
    /// whether anything was copied.
    @discardableResult
    public static func copyIfMissing(from source: URL, to destination: URL) throws -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path), try containsVault(at: source), try !containsVault(at: destination) else {
            return false
        }
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let from = try DatabaseQueue(path: source.path)
        let to = try DatabaseQueue(path: destination.path)
        try from.backup(to: to)
        return true
    }

    private static func containsVault(at url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return try DatabaseQueue(path: url.path).read { db in
            try db.tableExists(HeaderRow.databaseTableName) && HeaderRow.fetchCount(db) > 0
        }
    }

    private init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    public static func inMemory() throws -> VaultDatabase {
        try VaultDatabase(writer: DatabaseQueue(configuration: configuration))
    }

    public static func defaultURL(appGroup: String = appGroupIdentifier) throws -> URL {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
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
        migrator.registerMigration("v2-item-conflicts") { db in
            try db.create(table: ConflictRow.databaseTableName) { t in
                t.primaryKey("itemID", .text)
                t.column("vaultID", .text).notNull()
                t.column("keyVersion", .integer).notNull()
                t.column("formatVersion", .integer).notNull()
                t.column("payload", .blob).notNull()
                t.column("isDeleted", .boolean).notNull()
                t.column("ckSystemFields", .blob)
            }
        }
        migrator.registerMigration("v3-header-fallback-and-local-state") { db in
            try db.alter(table: HeaderRow.databaseTableName) { t in
                t.add(column: "previousHeader", .blob)
            }
            try db.create(table: LocalStateRow.databaseTableName) { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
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

    /// A remote header can't be verified while the vault is locked, so the header it replaces
    /// is kept as a fallback until an unlock confirms the new one.
    public func applyRemoteHeader(_ header: VaultHeader, ckSystemFields: Data?) throws {
        try writer.write { db in
            let encoded = try Self.encode(header)
            let existing = try HeaderRow.fetchOne(db, key: header.vaultID.uuidString)
            let previous = existing.flatMap { $0.header == encoded ? $0.previousHeader : $0.header }
            if let existing { try Self.retire(db, existing, replacedBy: header) }
            try HeaderRow(
                vaultID: header.vaultID.uuidString, header: encoded, ckSystemFields: ckSystemFields, previousHeader: previous
            ).save(db)
        }
    }

    public func previousHeader(vaultID: UUID) throws -> VaultHeader? {
        try writer.read { db in
            try HeaderRow.fetchOne(db, key: vaultID.uuidString)?.previousHeader.map(Self.decode)
        }
    }

    /// The current header failed verification: go back to the last trusted one.
    @discardableResult
    public func restorePreviousHeader(vaultID: UUID) throws -> VaultHeader? {
        try writer.write { db in
            guard var row = try HeaderRow.fetchOne(db, key: vaultID.uuidString), let previous = row.previousHeader else {
                return nil
            }
            row.header = previous
            row.previousHeader = nil
            try row.save(db)
            try Self.removeLocalValues(db, prefix: Self.retiredHeaderPrefix(row.vaultID))
            return try Self.decode(previous)
        }
    }

    /// The current header was verified with the vault key; the fallback is no longer needed.
    public func confirmHeader(vaultID: UUID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE vaultHeader SET previousHeader = NULL WHERE vaultID = ?", arguments: [vaultID.uuidString])
        }
    }

    // MARK: Local state

    /// The vault this device belongs to. Headers for other vault IDs (e.g. injected by a
    /// compromised sync server) are ignored once this is set.
    public func pinnedVaultID() throws -> UUID? {
        try writer.read { db in
            try LocalStateRow.fetchOne(db, key: "pinnedVaultID").flatMap { UUID(uuidString: $0.value) }
        }
    }

    public func pinVault(_ vaultID: UUID) throws {
        try writer.write { db in
            try LocalStateRow(key: "pinnedVaultID", value: vaultID.uuidString).save(db)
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
                let existing = try ItemRow.fetchOne(db, key: record.itemID.uuidString)
                var row = ItemRow(record, deletedAt: record.isDeleted ? (existing?.deletedAt ?? now) : nil)
                row.ckSystemFields = existing?.ckSystemFields
                try row.save(db)
                try Self.enqueue(db, vaultID: record.vaultID, kind: .item, recordID: record.itemID, now: now)
            }
        }
    }

    /// Unsealed tombstone for storage-level tests; the vault session writes sealed ones via `saveItem`.
    func deleteItem(itemID: UUID, now: Date = Date()) throws {
        try writer.write { db in
            guard let existing = try ItemRow.fetchOne(db, key: itemID.uuidString) else {
                throw StorageError.itemNotFound(itemID)
            }
            let vaultID = try existing.toRecord().vaultID
            var tombstone = ItemRow(
                EncryptedItemRecord(
                    itemID: itemID, vaultID: vaultID, keyVersion: existing.keyVersion,
                    formatVersion: existing.formatVersion, payload: Data(), isDeleted: true
                ),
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
    public func updateItemSystemFields(itemID: UUID, ckSystemFields: Data?) throws {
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

    // MARK: Sync conflicts

    /// Parks the server's version of an item that conflicts with an unsent local edit,
    /// until the vault is unlocked and the two can be decrypted and merged.
    public func saveConflict(serverVersion record: EncryptedItemRecord) throws {
        try writer.write { db in
            try ConflictRow(record).save(db)
        }
    }

    public func hasConflict(itemID: UUID) throws -> Bool {
        try writer.read { db in try ConflictRow.exists(db, key: itemID.uuidString) }
    }

    public func conflicts(vaultID: UUID) throws -> [ItemConflict] {
        try writer.read { db in
            try ConflictRow.filter(Column("vaultID") == vaultID.uuidString).fetchAll(db).map { row in
                let server = try row.toRecord()
                let local = try ItemRow.fetchOne(db, key: row.itemID)?.toRecord()
                return ItemConflict(local: local, server: server)
            }
        }
    }

    /// Stores the merged item on top of the server's change tag (so the upload succeeds),
    /// queues it for upload and clears the conflict, all in one transaction.
    public func resolveConflict(itemID: UUID, resolved: EncryptedItemRecord, now: Date = Date()) throws {
        try writer.write { db in
            guard let conflict = try ConflictRow.fetchOne(db, key: itemID.uuidString) else { return }
            let existingDeletedAt = try ItemRow.fetchOne(db, key: itemID.uuidString)?.deletedAt
            var row = ItemRow(resolved, deletedAt: resolved.isDeleted ? (existingDeletedAt ?? now) : nil)
            row.ckSystemFields = conflict.ckSystemFields
            try row.save(db)
            try Self.enqueue(db, vaultID: resolved.vaultID, kind: .item, recordID: itemID, now: now)
            _ = try ConflictRow.deleteOne(db, key: itemID.uuidString)
        }
    }

    /// The remote version was verified and is newer: it becomes the stored item. Not queued
    /// for upload, since the server already has it.
    public func acceptRemoteVersion(itemID: UUID, now: Date = Date()) throws {
        try writer.write { db in
            guard let conflict = try ConflictRow.fetchOne(db, key: itemID.uuidString) else { return }
            let record = try conflict.toRecord()
            let existingDeletedAt = try ItemRow.fetchOne(db, key: itemID.uuidString)?.deletedAt
            try PendingChangeRow
                .filter(Column("kind") == PendingChangeKind.reseal.rawValue && Column("recordID") == itemID.uuidString)
                .deleteAll(db)
            try ItemRow(record, deletedAt: record.isDeleted ? (existingDeletedAt ?? now) : nil).save(db)
            _ = try ConflictRow.deleteOne(db, key: itemID.uuidString)
        }
    }

    /// The remote version is older than ours (stale or replayed): keep ours and upload it on
    /// top of the server's change tag.
    public func rejectRemoteVersion(itemID: UUID, now: Date = Date()) throws {
        try writer.write { db in
            guard let conflict = try ConflictRow.fetchOne(db, key: itemID.uuidString) else { return }
            if var local = try ItemRow.fetchOne(db, key: itemID.uuidString) {
                local.ckSystemFields = conflict.ckSystemFields
                try local.save(db)
                try Self.enqueue(db, vaultID: try local.toRecord().vaultID, kind: .item, recordID: itemID, now: now)
            }
            _ = try ConflictRow.deleteOne(db, key: itemID.uuidString)
        }
    }

    // MARK: Sync metadata

    public func headerSystemFields(vaultID: UUID) throws -> Data? {
        try writer.read { db in try HeaderRow.fetchOne(db, key: vaultID.uuidString)?.ckSystemFields }
    }

    public func updateHeaderSystemFields(vaultID: UUID, ckSystemFields: Data?) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE vaultHeader SET ckSystemFields = ? WHERE vaultID = ?",
                arguments: [ckSystemFields, vaultID.uuidString]
            )
        }
    }

    /// After signing out of iCloud or switching accounts: server change tags and sync state
    /// belong to the old account. Local data is kept.
    public func resetSyncMetadata() throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE item SET ckSystemFields = NULL")
            try db.execute(sql: "UPDATE vaultHeader SET ckSystemFields = NULL")
            try db.execute(sql: "DELETE FROM syncState")
            try db.execute(sql: "DELETE FROM itemConflict")
        }
    }

    /// The vault's iCloud zone disappeared but this device keeps the vault: forget the server
    /// metadata for it and queue everything to be uploaded again.
    public func prepareReupload(vaultID: UUID, now: Date = Date()) throws {
        try writer.write { db in
            let id = vaultID.uuidString
            try db.execute(sql: "UPDATE item SET ckSystemFields = NULL WHERE vaultID = ?", arguments: [id])
            try db.execute(sql: "UPDATE vaultHeader SET ckSystemFields = NULL WHERE vaultID = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM itemConflict WHERE vaultID = ?", arguments: [id])
            // Additional vaults have no header; their zone is recreated when the first item is sent.
            if try HeaderRow.exists(db, key: id) {
                try Self.enqueue(db, vaultID: vaultID, kind: .header, recordID: vaultID, now: now)
            }
            _ = try LocalStateRow.deleteOne(db, key: Self.removedZonePrefix + id)
            for item in try ItemRow.filter(Column("vaultID") == id).fetchAll(db) {
                try Self.enqueue(db, vaultID: vaultID, kind: .item, recordID: try item.toRecord().itemID, now: now)
            }
        }
    }

    /// Removes a vault and everything belonging to it from this device.
    public func deleteVault(_ vaultID: UUID) throws {
        try writer.write { db in
            let id = vaultID.uuidString
            for table in ["item", "itemConflict", "pendingChange", "vaultHeader"] {
                try db.execute(sql: "DELETE FROM \(table) WHERE vaultID = ?", arguments: [id])
            }
            try db.execute(sql: "DELETE FROM localState WHERE key = 'pinnedVaultID' AND value = ?", arguments: [id])
            try Self.removeLocalValues(db, prefix: Self.retiredHeaderPrefix(id))
            try Self.removeLocalValues(db, prefix: Self.unsentEditPrefix(id))
            _ = try LocalStateRow.deleteOne(db, key: Self.removedZonePrefix + id)
        }
    }

    private static let removedZonePrefix = "removedZone/"

    /// Remembers that a vault's iCloud zone is gone until the vault is deleted here or uploaded again.
    public func markZoneRemoved(vaultID: UUID) throws {
        try writer.write { db in
            try LocalStateRow(key: Self.removedZonePrefix + vaultID.uuidString, value: "").save(db)
        }
    }

    public func vaultsWithRemovedZone() throws -> [UUID] {
        try writer.read { db in
            try LocalStateRow.fetchAll(db).filter { $0.key.hasPrefix(Self.removedZonePrefix) }
                .compactMap { UUID(uuidString: String($0.key.dropFirst(Self.removedZonePrefix.count))) }
        }
    }

    /// Queues every header and item (including tombstones) for upload, e.g. to a newly signed-in account.
    public func enqueueAllRecords(now: Date = Date()) throws {
        try writer.write { db in
            for header in try HeaderRow.fetchAll(db) {
                guard let vaultID = UUID(uuidString: header.vaultID) else { continue }
                try Self.enqueue(db, vaultID: vaultID, kind: .header, recordID: vaultID, now: now)
            }
            for item in try ItemRow.fetchAll(db) {
                let record = try item.toRecord()
                try Self.enqueue(db, vaultID: record.vaultID, kind: .item, recordID: record.itemID, now: now)
            }
        }
    }

    // MARK: Pending changes

    public func pendingChange(kind: PendingChangeKind, recordID: UUID) throws -> PendingChange? {
        try pendingChanges().last { $0.kind == kind && $0.recordID == recordID }
    }

    public func discardPendingChanges(kind: PendingChangeKind, recordID: UUID) throws {
        try writer.write { db in
            _ = try PendingChangeRow
                .filter(Column("kind") == kind.rawValue && Column("recordID") == recordID.uuidString)
                .deleteAll(db)
        }
    }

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

    static func enqueue(_ db: Database, vaultID: UUID, kind: PendingChangeKind, recordID: UUID, now: Date) throws {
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
