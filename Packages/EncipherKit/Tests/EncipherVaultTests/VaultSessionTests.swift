import CryptoKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let password = "correct horse battery"

private func makeSession(_ db: VaultDatabase, autoLock: TimeInterval? = 300) -> VaultSession {
    VaultSession(database: db, autoLockInterval: autoLock, kdfPolicy: fastPolicy) {
        KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
    }
}

private func login(_ title: String, username: String = "alice", password: String = "pw1", url: String = "example.com") -> VaultItem {
    VaultItem(title: title, content: .login(Login(username: username, password: password, urls: [LoginURL(url)])))
}

@Suite struct VaultSessionTests {
    let db: VaultDatabase
    let session: VaultSession
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        db = try VaultDatabase.inMemory()
        session = makeSession(db)
    }

    @Test func changingThePasswordBringsItsWarningsBack() async throws {
        _ = try await session.createVault(password: password)
        var item = login("Bank")
        item.ignoredWarnings = ["weak"]
        item = try await session.save(item)
        item.title = "My bank"
        item = try await session.save(item)
        #expect(item.ignoredWarnings == ["weak"])
        item.content = .login(Login(username: "alice", password: "pw2"))
        #expect(try await session.save(item).ignoredWarnings.isEmpty)
    }

    @Test func additionalVaultsOpenWithTheMainVault() async throws {
        _ = try await session.createVault(password: password)
        let work = try await session.addVault(named: "Work", colorIndex: 2)
        try await session.save(login("GitHub"), inVault: work)
        try await session.save(login("Bank"))

        #expect(try await session.vaults().map(\.name) == ["Personal", "Work"])
        #expect(try await session.items(inVault: work).map(\.title) == ["GitHub"])
        #expect(try await session.items().map(\.title) == ["Bank", "GitHub"], "Profiles must stay hidden")
        #expect(try db.items(vaultID: work).count == 1, "Items live under their own vault (and iCloud zone)")

        await session.lock()
        try await session.unlock(password: password)
        #expect(try await session.items(inVault: work).map(\.title) == ["GitHub"])
        #expect(try await session.undecryptableItemIDs().isEmpty)
    }

    @Test func otherVaultItemsAreSealedWithTheirOwnKey() async throws {
        _ = try await session.createVault(password: password)
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        try await session.save(login("GitHub"), inVault: work)
        let record = try #require(try db.items(vaultID: work).first)
        let mainVault = try #require(await session.vaultID())
        #expect(record.vaultID == work)
        #expect(record.vaultID != mainVault)
    }

    @Test func itemsMoveBetweenVaultsAndVaultsCanBeRenamedAndRemoved() async throws {
        _ = try await session.createVault(password: password)
        let main = try #require(await session.vaultID())
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        let saved = try await session.save(login("GitHub"))

        let moved = try await session.moveItem(id: saved.id, toVault: work)
        #expect(try await session.vaultID(ofItem: moved.id) == work)
        #expect(try await session.items(inVault: main).isEmpty)

        try await session.updateVault(work, name: "Team", colorIndex: 3)
        try await session.updateVault(main, name: "Home", colorIndex: 4)
        #expect(try await session.vaults().map(\.name) == ["Home", "Team"])

        try await session.removeVault(work)
        #expect(try await session.vaults().map(\.name) == ["Home"])
        #expect(try db.items(vaultID: work).isEmpty)
        await #expect(throws: VaultSessionError.noVault) { try await session.removeVault(main) }
    }

    @Test func vaultsKeepWebsiteAndLogo() async throws {
        _ = try await session.createVault(password: password)
        let main = try #require(await session.vaultID())
        let work = try await session.addVault(named: "Work", colorIndex: 1, website: "ekohe.com", logoURL: nil)
        try await session.updateVault(main, name: "Home", colorIndex: 0, website: nil, logoURL: "https://example.com/logo.png")

        var vaults = try await session.vaults()
        #expect(vaults.map(\.website) == [nil, "ekohe.com"])
        #expect(vaults.map(\.logoURL) == ["https://example.com/logo.png", nil])

        try await session.updateVault(work, name: "Work", colorIndex: 1, website: nil, logoURL: "https://ekohe.com/logo.png")
        await session.lock()
        try await session.unlock(password: password)
        vaults = try await session.vaults()
        #expect(vaults.last?.website == nil)
        #expect(vaults.last?.logoURL == "https://ekohe.com/logo.png")
    }

    @Test func otherVaultsSurviveRotationAndBackupIncludesThem() async throws {
        _ = try await session.createVault(password: password)
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        try await session.save(login("GitHub"), inVault: work)
        _ = try await session.rotateVaultKey(password: password)
        await session.lock()
        try await session.unlock(password: password)
        #expect(try await session.items(inVault: work).map(\.title) == ["GitHub"])

        let backup = try await session.exportBackup(masterPassword: password, backupPassword: "backup purple hat stand")
        let restored = try VaultBackup.decrypt(backup, password: "backup purple hat stand", policy: fastPolicy)
        guard case .vaults(let vaults) = restored else { Issue.record("expected every vault"); return }
        #expect(vaults.map { $0.items.map(\.title) } == [[], ["GitHub"]])
    }

    @Test func vaultOrderIsKeptAndNewVaultsGoLast() async throws {
        _ = try await session.createVault(password: password)
        let main = try #require(await session.vaultID())
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        let bills = try await session.addVault(named: "Bills", colorIndex: 1)
        #expect(try await session.vaults().map(\.id) == [main, bills, work])

        try await session.setVaultOrder([work, main, bills])
        try await session.updateVault(work, name: "Team", colorIndex: 2)
        let added = try await session.addVault(named: "Added", colorIndex: 1)
        await session.lock()
        try await session.unlock(password: password)
        #expect(try await session.vaults().map(\.id) == [work, main, bills, added])
    }

    @Test func localCacheIsBoundToNameAndLockedWithTheVault() async throws {
        _ = try await session.createVault(password: password)
        let icon = Data("png bytes".utf8)
        let sealed = try await session.sealLocalCache(icon, name: "github.com")
        #expect(sealed.range(of: icon) == nil)
        #expect(try await session.openLocalCache(sealed, name: "github.com") == icon)
        await #expect(throws: (any Error).self) { try await session.openLocalCache(sealed, name: "evil.com") }

        await session.lock()
        await #expect(throws: VaultSessionError.locked) { try await session.openLocalCache(sealed, name: "github.com") }
        try await session.unlock(password: password)
        _ = try await session.rotateVaultKey(password: password)
        await #expect(throws: (any Error).self) { try await session.openLocalCache(sealed, name: "github.com") }
    }

    @Test func lifecycleFromNoVaultToLockedAndBack() async throws {
        #expect(try await session.state() == .noVault)
        _ = try await session.createVault(password: password)
        #expect(try await session.state() == .unlocked)
        await session.lock()
        #expect(try await session.state() == .locked)
        await #expect(throws: VaultSessionError.locked) { try await session.items() }
        try await session.unlock(password: password)
        #expect(try await session.state() == .unlocked)
    }

    @Test func rejectsShortPasswordAndSecondVault() async throws {
        await #expect(throws: VaultSessionError.passwordTooShort(minimum: 10)) {
            try await session.createVault(password: "short")
        }
        await #expect(throws: VaultSessionError.passwordTooWeak) {
            try await session.createVault(password: "password12")
        }
        _ = try await session.createVault(password: password)
        await #expect(throws: VaultSessionError.vaultAlreadyExists) {
            try await session.createVault(password: password)
        }
    }

    @Test func wrongPasswordStaysLocked() async throws {
        _ = try await session.createVault(password: password)
        await session.lock()
        await #expect(throws: CryptoError.authenticationFailed) { try await session.unlock(password: "wrong password!") }
        #expect(try await session.state() == .locked)
    }

    @Test func itemsPersistAndDecryptInAFreshSession() async throws {
        _ = try await session.createVault(password: password)
        let saved = try await session.save(login("Bank"))
        let other = makeSession(db)
        try await other.unlock(password: password)
        #expect(try await other.items() == [saved])
    }

    @Test func recoveryKeyUnlocks() async throws {
        let recovery = try await session.createVault(password: password)
        await session.lock()
        try await session.unlock(recoveryKey: RecoveryKey(displayString: recovery.displayString))
        #expect(try await session.state() == .unlocked)
    }

    @Test func passwordChangeGoesToHistoryAndKeepsCreatedAt() async throws {
        _ = try await session.createVault(password: password)
        var item = try await session.save(login("Bank", password: "old"), now: t0)
        let createdAt = item.createdAt
        item.content = .login(Login(username: "alice", password: "new", urls: ["example.com"]))
        item.createdAt = t0.addingTimeInterval(-9999)
        let updated = try await session.save(item, now: t0.addingTimeInterval(60))

        #expect(updated.createdAt == createdAt)
        #expect(updated.modifiedAt == t0.addingTimeInterval(60))
        #expect(updated.passwordHistory == [PasswordHistoryEntry(password: "old", retiredAt: t0.addingTimeInterval(60))])
    }

    @Test func deleteRemovesFromListAndQueuesTombstone() async throws {
        _ = try await session.createVault(password: password)
        let item = try await session.save(login("Bank"))
        try await session.delete(id: item.id)
        #expect(try await session.items().isEmpty)
        #expect(try db.items(vaultID: db.headers()[0].vaultID, includeDeleted: true).first?.isDeleted == true)
    }

    @Test func searchMatchesAllTermsAcrossFieldsIgnoringCaseAndAccents() async throws {
        _ = try await session.createVault(password: password)
        try await session.save(login("Café Bank", username: "alice", url: "bank.example"))
        try await session.save(login("Mail", username: "bob", url: "mail.example"))
        try await session.save(VaultItem(title: "Work card", content: .card(Card(cardholderName: "Alice Smith", number: "4111"))))

        #expect(try await session.search("cafe").map(\.title) == ["Café Bank"])
        #expect(try await session.search("ALICE").map(\.title) == ["Café Bank", "Work card"])
        #expect(try await session.search("alice bank").map(\.title) == ["Café Bank"])
        #expect(try await session.search("mail.example").map(\.title) == ["Mail"])
        #expect(try await session.search("  ").count == 3)
    }

    @Test func autoLocksAfterIdleIntervalAndActivityExtendsIt() async throws {
        let session = makeSession(db, autoLock: 60)
        _ = try await session.createVault(password: password, now: t0)
        #expect(await session.enforceAutoLock(now: t0.addingTimeInterval(59)) == false)
        await session.recordActivity(now: t0.addingTimeInterval(50))
        #expect(await session.enforceAutoLock(now: t0.addingTimeInterval(100)) == false)
        #expect(await session.enforceAutoLock(now: t0.addingTimeInterval(110)) == true)
        #expect(try await session.state() == .locked)
    }

    @Test func autoLockDisabledWhenIntervalIsNil() async throws {
        let session = makeSession(db, autoLock: nil)
        _ = try await session.createVault(password: password, now: t0)
        #expect(await session.enforceAutoLock(now: t0.addingTimeInterval(1_000_000)) == false)
    }

    @Test func publishesStateChanges() async throws {
        _ = try await session.createVault(password: password)
        var iterator = session.stateChanges.makeAsyncIterator()
        #expect(await iterator.next() == .unlocked)
        await session.lock()
        #expect(await iterator.next() == .locked)
    }

    @Test func changePasswordRequiresCurrentPassword() async throws {
        _ = try await session.createVault(password: password)
        await #expect(throws: CryptoError.authenticationFailed) {
            try await session.changePassword(current: "not the password", new: "another long one")
        }
        try await session.changePassword(current: password, new: "another long one")
        await session.lock()
        await #expect(throws: CryptoError.authenticationFailed) { try await session.unlock(password: password) }
        try await session.unlock(password: "another long one")
    }

    @Test func importSkipsItemsAlreadyInVaultAndRepeatsInFile() async throws {
        _ = try await session.createVault(password: password)
        try await session.save(login("Bank", username: "alice", password: "pw1", url: "bank.example"))

        let summary = try await session.importItems([
            login("Bank (imported)", username: "alice", password: "pw1", url: "BANK.example"),
            login("Mail", username: "bob", password: "pw2", url: "mail.example"),
            login("Mail again", username: "bob", password: "pw2", url: "mail.example"),
            VaultItem(title: "Note", content: .secureNote, notes: "hello"),
        ])
        #expect(summary == ImportSummary(imported: 2, duplicates: 2))
        #expect(try await session.items().map(\.title) == ["Bank", "Mail", "Note"])
    }

    @Test func regeneratingRecoveryKeyNeedsPasswordAndRevokesOldKey() async throws {
        let oldRecovery = try await session.createVault(password: password)
        await #expect(throws: CryptoError.authenticationFailed) {
            try await session.regenerateRecoveryKey(password: "not the password")
        }
        let newRecovery = try await session.regenerateRecoveryKey(password: password)
        await session.lock()
        await #expect(throws: CryptoError.authenticationFailed) { try await session.unlock(recoveryKey: oldRecovery) }
        try await session.unlock(recoveryKey: newRecovery)
    }

    @Test func rotationReencryptsItemsAndReplacesRecoveryKey() async throws {
        let oldRecovery = try await session.createVault(password: password)
        let item = try await session.save(login("Bank"))
        let newRecovery = try await session.rotateVaultKey(password: password)

        #expect(try db.items(vaultID: db.headers()[0].vaultID).allSatisfy { $0.keyVersion == 2 })
        #expect(try await session.items() == [item])

        await session.lock()
        await #expect(throws: CryptoError.authenticationFailed) { try await session.unlock(recoveryKey: oldRecovery) }
        try await session.unlock(recoveryKey: newRecovery)
        #expect(try await session.items() == [item])
    }

    @Test func rotationOnAnotherDeviceLocksThisSessionOnReload() async throws {
        _ = try await session.createVault(password: password)
        try await session.save(login("Bank"))
        let otherDevice = makeSession(db)
        try await otherDevice.unlock(password: password)
        _ = try await otherDevice.rotateVaultKey(password: password)

        try await session.reload()
        #expect(try await session.state() == .locked)
        try await session.unlock(password: password)
        #expect(try await session.items().map(\.title) == ["Bank"])
    }

    @Test func corruptRecordIsReportedNotFatal() async throws {
        _ = try await session.createVault(password: password)
        try await session.save(login("Good"))
        let vaultID = try db.headers()[0].vaultID
        let badID = UUID()
        _ = try db.applyRemoteItem(EncryptedItemRecord(
            itemID: badID, vaultID: vaultID, keyVersion: 1, formatVersion: 1, payload: Data(repeating: 0, count: 40), isDeleted: false
        ))

        try await session.reload()
        #expect(try await session.items().map(\.title) == ["Good"])
        #expect(try await session.undecryptableItemIDs() == [badID])
        await #expect(throws: VaultSessionError.undecryptableItemsPresent) {
            try await session.rotateVaultKey(password: password)
        }
    }
}
