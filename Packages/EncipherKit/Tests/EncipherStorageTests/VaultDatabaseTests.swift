import CryptoKit
import EncipherCrypto
import EncipherModels
import Foundation
import Testing
@testable import EncipherStorage

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))

private func makeVault() throws -> NewVault {
    let params = KDFParams(salt: Data(repeating: 9, count: 16), opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
    return try VaultKeyring.createVault(password: SecretBytes(password: "pw"), kdfParams: params, policy: fastPolicy)
}

private func sealed(_ title: String, vault: NewVault, id: UUID = UUID()) throws -> EncryptedItemRecord {
    try ItemCodec.seal(VaultItem(id: id, title: title, content: .secureNote), vaultID: vault.header.vaultID, keyVersion: 1, vaultKey: vault.vaultKey)
}

private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "encipher-tests-\(UUID().uuidString)/vault.sqlite")
}

@Suite struct VaultDatabaseTests {
    let db: VaultDatabase
    let vault: NewVault

    init() throws {
        db = try VaultDatabase(url: temporaryURL())
        vault = try makeVault()
    }

    @Test func persistsAcrossReopenAndDecrypts() throws {
        let url = temporaryURL()
        let record = try sealed("Bank", vault: vault)
        do {
            let first = try VaultDatabase(url: url)
            try first.saveHeader(vault.header)
            try first.saveItem(record)
        }
        let reopened = try VaultDatabase(url: url)
        let header = try #require(try reopened.header(vaultID: vault.header.vaultID))
        let key = try VaultKeyring.unlock(header, password: SecretBytes(password: "pw"), policy: fastPolicy)
        let stored = try #require(try reopened.item(itemID: record.itemID))
        #expect(try ItemCodec.open(stored, vaultKey: key).title == "Bank")
    }

    @Test func localSavesAreQueuedOncePerRecord() throws {
        let record = try sealed("A", vault: vault)
        try db.saveHeader(vault.header)
        try db.saveItem(record)
        try db.saveItem(record)
        let pending = try db.pendingChanges()
        #expect(pending.map(\.kind) == [.header, .item])
        #expect(pending.last?.recordID == record.itemID)
    }

    @Test func editAfterSyncPickupStaysQueued() throws {
        let record = try sealed("A", vault: vault)
        try db.saveItem(record)
        let pickedUp = try db.pendingChanges()
        try db.saveItem(try sealed("A2", vault: vault, id: record.itemID))
        try db.removePendingChanges(pickedUp)
        #expect(try db.pendingChanges().map(\.recordID) == [record.itemID])
    }

    @Test func localSavePreservesServerSystemFields() throws {
        let record = try sealed("A", vault: vault)
        try db.saveItem(record)
        try db.updateItemSystemFields(itemID: record.itemID, ckSystemFields: Data([1, 2, 3]))
        try db.saveItem(try sealed("A2", vault: vault, id: record.itemID))
        #expect(try db.item(itemID: record.itemID)?.ckSystemFields == Data([1, 2, 3]))
    }

    @Test func deleteLeavesQueuedTombstoneHiddenFromList() throws {
        let record = try sealed("A", vault: vault)
        try db.saveItem(record)
        try db.removePendingChanges(try db.pendingChanges())
        try db.deleteItem(itemID: record.itemID)

        #expect(try db.items(vaultID: vault.header.vaultID).isEmpty)
        let tombstone = try #require(try db.items(vaultID: vault.header.vaultID, includeDeleted: true).first)
        #expect(tombstone.isDeleted)
        #expect(tombstone.payload.isEmpty)
        #expect(try db.pendingChanges().map(\.recordID) == [record.itemID])
    }

    @Test func deletingUnknownItemThrows() {
        let id = UUID()
        #expect(throws: StorageError.itemNotFound(id)) { try db.deleteItem(itemID: id) }
    }

    @Test func remoteChangesAreNotQueued() throws {
        let result = try db.applyRemoteItem(try sealed("Remote", vault: vault))
        #expect(result == .applied)
        #expect(try db.pendingChanges().isEmpty)
    }

    @Test func remoteChangeDoesNotOverwriteUnsentLocalEdit() throws {
        let local = try sealed("Local", vault: vault)
        try db.saveItem(local)
        let remote = try sealed("Remote", vault: vault, id: local.itemID)
        let result = try db.applyRemoteItem(remote)
        #expect(result == .conflict(local: local))
        #expect(try db.item(itemID: local.itemID)?.payload == local.payload)
    }

    @Test func prunesOnlyOldUploadedTombstones() throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let old = try sealed("old", vault: vault)
        let recent = try sealed("recent", vault: vault)
        let unsent = try sealed("unsent", vault: vault)
        for record in [old, recent, unsent] { try db.saveItem(record, now: start) }
        try db.removePendingChanges(try db.pendingChanges())

        try db.deleteItem(itemID: old.itemID, now: start)
        try db.deleteItem(itemID: unsent.itemID, now: start)
        try db.deleteItem(itemID: recent.itemID, now: start.addingTimeInterval(80 * 86_400))
        try db.removePendingChanges(try db.pendingChanges().filter { $0.recordID != unsent.itemID })

        let removed = try db.pruneTombstones(olderThan: start.addingTimeInterval(30 * 86_400))
        #expect(removed == 1)
        #expect(try db.item(itemID: old.itemID) == nil)
        #expect(try db.item(itemID: recent.itemID) != nil)
        #expect(try db.item(itemID: unsent.itemID) != nil)
    }

    @Test func syncStateRoundTripsAndClears() throws {
        #expect(try db.loadSyncState() == nil)
        try db.saveSyncState(Data([7, 7]))
        #expect(try db.loadSyncState() == Data([7, 7]))
        try db.saveSyncState(nil)
        #expect(try db.loadSyncState() == nil)
    }

    @Test func remoteHeaderKeepsSystemFieldsAndIsNotQueued() throws {
        try db.applyRemoteHeader(vault.header, ckSystemFields: Data([5]))
        #expect(try db.headers() == [vault.header])
        #expect(try db.pendingChanges().isEmpty)
    }
}
