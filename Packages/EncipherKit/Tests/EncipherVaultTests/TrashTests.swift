import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let password = "correct horse battery"

@Suite struct TrashTests {
    let db: VaultDatabase
    let session: VaultSession
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 60 * 60

    init() throws {
        db = try VaultDatabase.inMemory()
        session = VaultSession(database: db, autoLockInterval: nil, kdfPolicy: fastPolicy) {
            KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
        }
    }

    private func login(_ title: String) -> VaultItem {
        VaultItem(title: title, content: .login(Login(username: "alice", password: "pw-\(title)", urls: [LoginURL("\(title.lowercased()).com")])))
    }

    @Test func trashedItemsLeaveEveryListAndCanBeRestored() async throws {
        _ = try await session.createVault(password: password, now: t0)
        let main = try #require(await session.vaultID())
        let bank = try await session.save(login("Bank"), now: t0)
        try await session.save(login("Shop"), now: t0)

        try await session.moveToTrash(id: bank.id, now: t0)
        #expect(try await session.items().map(\.title) == ["Shop"])
        #expect(try await session.items(inVault: main).map(\.title) == ["Shop"])
        #expect(try await session.search("bank").isEmpty)
        #expect(try await session.vaults().first?.itemCount == 1)
        #expect(try await session.trashedItems(inVault: main).map(\.title) == ["Bank"])
        #expect(try await session.item(id: bank.id).trashedAt == t0)

        try await session.restore(id: bank.id, now: t0)
        #expect(try await session.items().map(\.title) == ["Bank", "Shop"])
        #expect(try await session.trashedItems(inVault: main).isEmpty)
    }

    @Test func trashIsKeptThirtyDaysThenPurgedOnUnlock() async throws {
        _ = try await session.createVault(password: password, now: t0)
        let main = try #require(await session.vaultID())
        let bank = try await session.save(login("Bank"), now: t0)
        try await session.moveToTrash(id: bank.id, now: t0)

        await session.lock()
        try await session.unlock(password: password, now: t0.addingTimeInterval(29 * day))
        #expect(try await session.trashedItems(inVault: main).map(\.title) == ["Bank"])

        await session.lock()
        try await session.unlock(password: password, now: t0.addingTimeInterval(31 * day))
        #expect(try await session.trashedItems(inVault: main).isEmpty)
        let record = try db.items(vaultID: main, includeDeleted: true).first { $0.itemID == bank.id }
        #expect(record?.isDeleted == true, "Purging writes a tombstone, so other devices drop the item too")
    }

    @Test func emptyTrashOnlyEmptiesThatVault() async throws {
        _ = try await session.createVault(password: password, now: t0)
        let main = try #require(await session.vaultID())
        let work = try await session.addVault(named: "Work", colorIndex: 1, now: t0)
        let bank = try await session.save(login("Bank"), now: t0)
        let repo = try await session.save(login("GitHub"), inVault: work, now: t0)
        try await session.moveToTrash(id: bank.id, now: t0)
        try await session.moveToTrash(id: repo.id, now: t0)

        try await session.emptyTrash(inVault: main, now: t0)
        #expect(try await session.trashedItems(inVault: main).isEmpty)
        #expect(try await session.trashedItems(inVault: work).map(\.title) == ["GitHub"])
        await #expect(throws: VaultSessionError.itemNotFound(bank.id)) { try await session.item(id: bank.id) }
    }

    @Test func theNewerOfTrashAndEditWinsWhenDevicesDisagree() throws {
        var original = login("Bank")
        original.modifiedAt = t0
        var trashed = original
        trashed.trashedAt = t0.addingTimeInterval(60)
        trashed.modifiedAt = t0.addingTimeInterval(60)
        var edited = original
        edited.title = "Bank (joint)"
        edited.modifiedAt = t0.addingTimeInterval(30)
        #expect(ItemMerger.merge(local: trashed, remote: edited)?.trashedAt != nil)

        edited.modifiedAt = t0.addingTimeInterval(90)
        let merged = try #require(ItemMerger.merge(local: trashed, remote: edited))
        #expect(merged.trashedAt == nil, "An edit made after the delete brings the item back")
        #expect(merged.title == "Bank (joint)")
    }

    @Test func itemsSavedBeforeTrashExistedAreLive() throws {
        let json = #"{"id":"6F2C3E2A-8C1B-4B7A-9E0D-1A2B3C4D5E6F","title":"Old","content":{"secureNote":{}}}"#
        #expect(try JSONDecoder().decode(VaultItem.self, from: Data(json.utf8)).trashedAt == nil)
    }
}
