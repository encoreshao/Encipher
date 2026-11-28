import CloudKit
import CryptoKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import EncipherVault
import Foundation
import Testing
@testable import EncipherSync

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let password = "correct horse battery"

private func makeSession(_ db: VaultDatabase) -> VaultSession {
    VaultSession(database: db, kdfPolicy: fastPolicy) {
        KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
    }
}

private func login(_ title: String, password: String, id: UUID = UUID()) -> VaultItem {
    VaultItem(id: id, title: title, content: .login(Login(username: "alice", password: password, urls: ["example.com"])))
}

/// Everything device `from` would upload, as CloudKit records.
private func outgoingRecords(from db: VaultDatabase) throws -> [CKRecord] {
    let handler = SyncChangeHandler(database: db)
    return try handler.pendingUploads().records.compactMap { try handler.recordToSend($0) }
}

@Suite struct SyncRecordMapperTests {
    @Test func identifiersRoundTrip() {
        let vaultID = UUID()
        let itemID = UUID()
        #expect(SyncRecordMapper.identify(SyncRecordMapper.recordID(.header(vaultID: vaultID))) == .header(vaultID: vaultID))
        #expect(SyncRecordMapper.identify(SyncRecordMapper.recordID(.item(vaultID: vaultID, itemID: itemID)))
            == .item(vaultID: vaultID, itemID: itemID))
        #expect(SyncRecordMapper.vaultID(zoneID: SyncRecordMapper.zoneID(vaultID: vaultID)) == vaultID)
        #expect(SyncRecordMapper.identify(CKRecord.ID(recordName: "x", zoneID: CKRecordZone.ID(zoneName: "other"))) == nil)
    }

    @Test func itemRecordRoundTripsAndCarriesOnlyCiphertext() {
        let item = EncryptedItemRecord(itemID: UUID(), vaultID: UUID(), keyVersion: 3, formatVersion: 1,
                                       payload: Data([1, 2, 3]), isDeleted: false)
        let record = SyncRecordMapper.record(for: item)
        #expect(Set(record.allKeys()) == ["payload", "keyVersion", "formatVersion", "isDeleted"])

        let decoded = SyncRecordMapper.item(from: record)
        #expect(decoded?.itemID == item.itemID)
        #expect(decoded?.vaultID == item.vaultID)
        #expect(decoded?.keyVersion == 3)
        #expect(decoded?.payload == Data([1, 2, 3]))
        #expect(decoded?.isDeleted == false)
        #expect(decoded?.ckSystemFields != nil)
    }

    @Test func savedSystemFieldsRebuildTheSameRecord() {
        let item = EncryptedItemRecord(itemID: UUID(), vaultID: UUID(), keyVersion: 1, formatVersion: 1,
                                       payload: Data([9]), isDeleted: true)
        let original = SyncRecordMapper.record(for: item)
        var stored = item
        stored.ckSystemFields = SyncRecordMapper.systemFields(of: original)
        let rebuilt = SyncRecordMapper.record(for: stored)
        #expect(rebuilt.recordID == original.recordID)
        #expect(rebuilt.creationDate == original.creationDate)
        #expect(SyncRecordMapper.item(from: rebuilt)?.isDeleted == true)
    }

    @Test func headerRecordRoundTrips() async throws {
        let db = try VaultDatabase.inMemory()
        _ = try await makeSession(db).createVault(password: password)
        let header = try #require(try db.headers().first)
        let record = try SyncRecordMapper.record(for: header, systemFields: nil)
        #expect(SyncRecordMapper.header(from: record) == header)
    }
}

@Suite struct SyncChangeHandlerTests {
    let deviceA: VaultDatabase
    let deviceB: VaultDatabase
    let sessionA: VaultSession
    let sessionB: VaultSession

    init() throws {
        deviceA = try VaultDatabase.inMemory()
        deviceB = try VaultDatabase.inMemory()
        sessionA = makeSession(deviceA)
        sessionB = makeSession(deviceB)
    }

    private func vaultOnBothDevices() async throws {
        _ = try await sessionA.createVault(password: password)
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        try deviceA.removePendingChanges(deviceA.pendingChanges())
    }

    @Test func newDeviceReceivesVaultAndUnlocksIt() async throws {
        _ = try await sessionA.createVault(password: password)
        let bank = try await sessionA.save(login("Bank", password: "pw-1"))

        let changed = try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        #expect(changed)
        #expect(try deviceB.pendingChanges().isEmpty)
        #expect(try await sessionB.state() == .locked)

        try await sessionB.unlock(password: password)
        #expect(try await sessionB.items() == [bank])
    }

    @Test func pendingUploadsIncludeZoneForNewVault() async throws {
        _ = try await sessionA.createVault(password: password)
        let vaultID = try deviceA.headers()[0].vaultID
        try await sessionA.save(login("Bank", password: "pw"))
        let uploads = try SyncChangeHandler(database: deviceA).pendingUploads()
        #expect(uploads.zones == [SyncRecordMapper.zoneID(vaultID: vaultID)])
        #expect(uploads.records.count == 2)
    }

    @Test func didSaveStoresChangeTagAndKeepsLaterEditsQueued() async throws {
        try await vaultOnBothDevices()
        var item = try await sessionA.save(login("Bank", password: "pw-1"))
        let handler = SyncChangeHandler(database: deviceA)
        let recordID = SyncRecordMapper.recordID(.item(vaultID: try deviceA.headers()[0].vaultID, itemID: item.id))
        let pickedUp = try handler.pendingChange(for: recordID)
        let uploaded = try #require(try handler.recordToSend(recordID))

        item.title = "Bank (edited while uploading)"
        try await sessionA.save(item)
        try handler.didSave(uploaded, satisfying: pickedUp)

        #expect(try deviceA.item(itemID: item.id)?.ckSystemFields != nil)
        #expect(try deviceA.pendingChanges().map(\.recordID) == [item.id])
    }

    @Test func remoteEditDuringUnsentLocalEditIsParkedThenMergedOnUnlock() async throws {
        try await vaultOnBothDevices()
        try await sessionB.unlock(password: password)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let original = try await sessionA.save(login("Bank", password: "original"), now: t0)
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        try deviceA.removePendingChanges(deviceA.pendingChanges())
        try await sessionB.reload()

        // Both devices change the password offline; A's change is newer.
        var onB = try await sessionB.item(id: original.id)
        onB.content = .login(Login(username: "alice", password: "from-B", urls: ["example.com"]))
        try await sessionB.save(onB, now: t0.addingTimeInterval(60))
        var onA = original
        onA.content = .login(Login(username: "alice", password: "from-A", urls: ["example.com"]))
        try await sessionA.save(onA, now: t0.addingTimeInterval(120))

        // A's upload reaches B while B's edit is still unsent: parked, not applied.
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        #expect(try deviceB.hasConflict(itemID: original.id))
        #expect(try SyncChangeHandler(database: deviceB).recordToSend(
            SyncRecordMapper.recordID(.item(vaultID: deviceB.headers()[0].vaultID, itemID: original.id))) == nil)

        // Next unlock on B merges: A's newer password wins, B's goes to history, result is queued.
        await sessionB.lock()
        try await sessionB.unlock(password: password)
        let merged = try await sessionB.item(id: original.id)
        guard case .login(let mergedLogin) = merged.content else { Issue.record("not a login"); return }
        #expect(mergedLogin.password == "from-A")
        #expect(merged.passwordHistory.map(\.password).contains("from-B"))
        #expect(merged.passwordHistory.map(\.password).contains("original"))
        #expect(try !deviceB.hasConflict(itemID: original.id))
        #expect(try deviceB.pendingChanges().contains { $0.recordID == original.id })
    }

    @Test func serverRecordChangedWithSameContentSettlesWithoutConflict() async throws {
        try await vaultOnBothDevices()
        let item = try await sessionA.save(login("Bank", password: "pw"))
        let record = try #require(try outgoingRecords(from: deviceA).first { SyncRecordMapper.item(from: $0) != nil })

        let outcome = try SyncChangeHandler(database: deviceA).serverRecordChanged(record)
        #expect(outcome == .settled)
        #expect(try !deviceA.hasConflict(itemID: item.id))
        #expect(try deviceA.pendingChanges().isEmpty)
    }

    @Test func serverRecordChangedWithDifferentContentAwaitsMerge() async throws {
        try await vaultOnBothDevices()
        let item = try await sessionA.save(login("Bank", password: "pw"))
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        try await sessionB.unlock(password: password)
        var other = try await sessionB.item(id: item.id)
        other.title = "Bank (other device)"
        try await sessionB.save(other)
        let serverRecord = try #require(try outgoingRecords(from: deviceB).first { SyncRecordMapper.item(from: $0) != nil })

        let outcome = try SyncChangeHandler(database: deviceA).serverRecordChanged(serverRecord)
        #expect(outcome == .awaitingMerge)
        #expect(try deviceA.hasConflict(itemID: item.id))
    }

    @Test func fetchedHeaderReplacesUnsentLocalHeader() async throws {
        try await vaultOnBothDevices()
        try await sessionB.unlock(password: password)
        try await sessionB.changePassword(current: password, new: "password changed on B")
        try await sessionA.changePassword(current: password, new: "password changed on A")

        try SyncChangeHandler(database: deviceA).applyFetched(outgoingRecords(from: deviceB))
        #expect(try !deviceA.pendingChanges().contains { $0.kind == .header })

        await sessionA.lock()
        try await sessionA.unlock(password: "password changed on B")
    }

    @Test func accountResetClearsServerMetadataButKeepsData() async throws {
        _ = try await sessionA.createVault(password: password)
        let item = try await sessionA.save(login("Bank", password: "pw"))
        let handler = SyncChangeHandler(database: deviceA)
        for record in try outgoingRecords(from: deviceA) {
            try handler.didSave(record, satisfying: handler.pendingChange(for: record.recordID))
        }
        try deviceA.saveSyncState(Data([1]))

        try deviceA.resetSyncMetadata()
        #expect(try deviceA.item(itemID: item.id)?.ckSystemFields == nil)
        #expect(try deviceA.loadSyncState() == nil)
        #expect(try deviceA.item(itemID: item.id) != nil)

        try deviceA.enqueueAllRecords()
        #expect(try Set(deviceA.pendingChanges().map(\.kind)) == [.header, .item])
    }
}
