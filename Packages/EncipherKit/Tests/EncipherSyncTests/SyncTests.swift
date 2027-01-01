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

/// Attacks by a sync server that can replay, forge or inject records.
@Suite struct MaliciousServerTests {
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

    private func deliver(_ records: [CKRecord], to db: VaultDatabase) throws {
        try SyncChangeHandler(database: db).applyFetched(records)
    }

    private func upload(from db: VaultDatabase) throws -> [CKRecord] {
        let records = try outgoingRecords(from: db)
        try db.removePendingChanges(db.pendingChanges())
        return records
    }

    private func itemRecord(_ records: [CKRecord], _ id: UUID) throws -> CKRecord {
        try #require(records.first { SyncRecordMapper.item(from: $0)?.itemID == id })
    }

    private func vaultOnBothDevices() async throws {
        _ = try await sessionA.createVault(password: password)
        try deliver(upload(from: deviceA), to: deviceB)
        try await sessionB.unlock(password: password)
    }

    @Test func replayedOlderHeaderIsRefusedAndOursResent() async throws {
        _ = try await sessionA.createVault(password: password)
        let original = try upload(from: deviceA)
        try await sessionA.changePassword(current: password, new: "changed purple hat stand")
        _ = try upload(from: deviceA)

        try deliver(original, to: deviceA)
        #expect(try deviceA.headers().first?.revision == 2)
        #expect(try deviceA.pendingChanges().contains { $0.kind == .header })
        await sessionA.lock()
        await #expect(throws: CryptoError.authenticationFailed) { try await sessionA.unlock(password: password) }
        try await sessionA.unlock(password: "changed purple hat stand")
    }

    @Test func forgedHeaderFallsBackToTrustedOne() async throws {
        try await vaultOnBothDevices()
        await sessionB.lock()
        let genuine = try #require(try deviceA.headers().first)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(genuine)) as? [String: Any])
        json["revision"] = 50
        let forged = try JSONDecoder().decode(VaultHeader.self, from: JSONSerialization.data(withJSONObject: json))

        try deliver([SyncRecordMapper.record(for: forged, systemFields: nil)], to: deviceB)
        #expect(try deviceB.headers().first?.revision == 50)
        try await sessionB.unlock(password: password)
        #expect(try deviceB.headers().first == genuine)
    }

    @Test func oldPasswordIsRefusedAfterGenuineChangeElsewhere() async throws {
        try await vaultOnBothDevices()
        await sessionB.lock()
        try await sessionA.changePassword(current: password, new: "changed on A")
        try deliver(upload(from: deviceA), to: deviceB)

        await #expect(throws: VaultSessionError.passwordChangedOnAnotherDevice) {
            try await sessionB.unlock(password: password)
        }
        try await sessionB.unlock(password: "changed on A")
    }

    @Test func malformedVersionsFromServerAreDropped() throws {
        let item = SyncRecordMapper.record(for: EncryptedItemRecord(
            itemID: UUID(), vaultID: UUID(), keyVersion: 1, formatVersion: 1, payload: Data([1]), isDeleted: false))
        item["keyVersion"] = -1 as NSNumber
        #expect(SyncRecordMapper.item(from: item) == nil)
        item["keyVersion"] = (Int(UInt32.max) + 1) as NSNumber
        #expect(SyncRecordMapper.item(from: item) == nil)
    }

    @Test func forgedDeletionIsQuarantinedNotApplied() async throws {
        try await vaultOnBothDevices()
        let bank = try await sessionA.save(login("Bank", password: "pw"))
        try deliver(upload(from: deviceA), to: deviceB)
        try await sessionB.reload()

        let vaultID = try deviceA.headers()[0].vaultID
        let forged = EncryptedItemRecord(itemID: bank.id, vaultID: vaultID, keyVersion: 1, formatVersion: 1,
                                         payload: Data(), isDeleted: true)
        try deliver([SyncRecordMapper.record(for: forged)], to: deviceB)
        try await sessionB.reload()

        #expect(try await sessionB.items().map(\.id) == [bank.id])
        #expect(try await sessionB.unverifiedRemoteChangeCount() == 1)
        #expect(try await sessionB.undecryptableItemIDs().isEmpty)
    }

    @Test func replayedOlderItemVersionIsRefusedAndNewerReuploaded() async throws {
        try await vaultOnBothDevices()
        var bank = try await sessionA.save(login("Bank", password: "old-password"))
        let oldVersion = try itemRecord(upload(from: deviceA), bank.id)
        bank.content = .login(Login(username: "alice", password: "new-password", urls: ["example.com"]))
        try await sessionA.save(bank)
        try deliver(upload(from: deviceA), to: deviceB)
        try await sessionB.reload()

        try deliver([oldVersion], to: deviceB)
        try await sessionB.reload()

        guard case .login(let current) = try await sessionB.item(id: bank.id).content else { Issue.record("not a login"); return }
        #expect(current.password == "new-password")
        #expect(try deviceB.pendingChanges().contains { $0.recordID == bank.id })
    }

    @Test func genuineRemoteDeletionApplies() async throws {
        try await vaultOnBothDevices()
        let bank = try await sessionA.save(login("Bank", password: "pw"))
        try deliver(upload(from: deviceA), to: deviceB)
        try await sessionB.reload()

        try await sessionA.delete(id: bank.id)
        try deliver(upload(from: deviceA), to: deviceB)
        try await sessionB.reload()
        #expect(try await sessionB.items().isEmpty)
        #expect(try await sessionB.unverifiedRemoteChangeCount() == 0)
    }

    @Test func decoyVaultIsIgnoredOncePinned() async throws {
        try await vaultOnBothDevices()
        let decoyDB = try VaultDatabase.inMemory()
        _ = try await makeSession(decoyDB).createVault(password: "attacker's password")
        try deliver(outgoingRecords(from: decoyDB), to: deviceB)

        await sessionB.lock()
        try await sessionB.unlock(password: password)
        #expect(try deviceB.headers().count == 2)
    }
}

@Suite struct VaultLifecycleSyncTests {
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

    @Test func offlineVaultIsCombinedIntoTheICloudVault() async throws {
        _ = try await sessionA.createVault(password: password)
        try await sessionA.save(login("Bank", password: "pw"))
        let iCloudVault = try deviceA.headers()[0].vaultID

        // Device B was set up offline and made its own vault before the iCloud one arrived.
        _ = try await sessionB.createVault(password: "offline password")
        try await sessionB.save(VaultItem(title: "Notes", content: .secureNote, notes: "hello"))
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        #expect(try await sessionB.otherVaultIDs() == [iCloudVault])

        await #expect(throws: CryptoError.authenticationFailed) {
            try await sessionB.combine(into: iCloudVault, password: "wrong password!")
        }
        #expect(try deviceB.headers().count == 2)

        let result = try await sessionB.combine(into: iCloudVault, password: password)
        #expect(result.summary.imported == 1)
        #expect(await sessionB.vaultID() == iCloudVault)
        #expect(try await sessionB.items().map(\.title) == ["Bank", "Notes"])
        #expect(try deviceB.headers().map(\.vaultID) == [iCloudVault])
        #expect(try deviceB.pendingChanges().allSatisfy { $0.vaultID == iCloudVault })

        await sessionB.lock()
        try await sessionB.unlock(password: password)
    }

    @Test func deletingTheLocalVaultRemovesEverything() async throws {
        _ = try await sessionA.createVault(password: password)
        try await sessionA.save(login("Bank", password: "pw"))
        let vaultID = try deviceA.headers()[0].vaultID

        try await sessionA.deleteLocalVault()
        #expect(try await sessionA.state() == .noVault)
        #expect(try deviceA.items(vaultID: vaultID, includeDeleted: true).isEmpty)
        #expect(try deviceA.pendingChanges().isEmpty)
        #expect(try deviceA.pinnedVaultID() == nil)
    }

    @Test func reuploadForgetsServerMetadataAndQueuesEverything() async throws {
        _ = try await sessionA.createVault(password: password)
        let bank = try await sessionA.save(login("Bank", password: "pw"))
        let handler = SyncChangeHandler(database: deviceA)
        for record in try outgoingRecords(from: deviceA) {
            try handler.didSave(record, satisfying: handler.pendingChange(for: record.recordID))
        }
        let vaultID = try deviceA.headers()[0].vaultID
        #expect(try deviceA.pendingChanges().isEmpty)

        try deviceA.prepareReupload(vaultID: vaultID)
        #expect(try deviceA.item(itemID: bank.id)?.ckSystemFields == nil)
        #expect(try deviceA.headerSystemFields(vaultID: vaultID) == nil)
        #expect(try Set(deviceA.pendingChanges().map(\.recordID)) == [vaultID, bank.id])
        #expect(try handler.pendingUploads().zones == [SyncRecordMapper.zoneID(vaultID: vaultID)])
    }

    private func workVaultOnBothDevices() async throws -> UUID {
        _ = try await sessionA.createVault(password: password)
        let work = try await sessionA.addVault(named: "Work", colorIndex: 1)
        try await sessionA.save(login("Payroll", password: "pw"), inVault: work)
        try SyncChangeHandler(database: deviceB).applyFetched(outgoingRecords(from: deviceA))
        try deviceA.removePendingChanges(deviceA.pendingChanges())
        try await sessionB.unlock(password: password)
        return work
    }

    @Test func vaultWhoseZoneDisappearedIsKeptUntilTheUserDecides() async throws {
        let work = try await workVaultOnBothDevices()
        await sessionB.lock()
        try await sessionB.zoneRemoved(vaultID: work)
        try await sessionB.unlock(password: password)
        #expect(try await sessionB.items(inVault: work).map(\.title) == ["Payroll"])
        #expect(try await sessionB.vaultsMissingFromICloud().map(\.name) == ["Work"])

        try deviceB.prepareReupload(vaultID: work)
        #expect(try await sessionB.vaultsMissingFromICloud().isEmpty)
        #expect(try deviceB.pendingChanges().map(\.kind) == [.item], "An additional vault has no header to send")
    }

    @Test(arguments: [true, false]) func vaultRemovedElsewhereIsDroppedInEitherOrder(zoneFirst: Bool) async throws {
        let work = try await workVaultOnBothDevices()
        try await sessionA.removeVault(work)
        let records = try outgoingRecords(from: deviceA)
        if zoneFirst { try await sessionB.zoneRemoved(vaultID: work) }
        try SyncChangeHandler(database: deviceB).applyFetched(records)
        try await sessionB.reload()
        if !zoneFirst { try await sessionB.zoneRemoved(vaultID: work) }

        #expect(try await sessionB.vaults().map(\.isMain) == [true])
        #expect(try deviceB.items(vaultID: work, includeDeleted: true).isEmpty)
        #expect(try deviceB.vaultsWithRemovedZone().isEmpty)
    }
}
