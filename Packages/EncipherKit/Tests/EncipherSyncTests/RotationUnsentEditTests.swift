import CloudKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import EncipherVault
import Foundation
import Testing
@testable import EncipherSync

private let policy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let password = "correct horse battery"
private let newPassword = "another purple hat stand"

private func makeSession(_ db: VaultDatabase) -> VaultSession {
    VaultSession(database: db, kdfPolicy: policy) {
        KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
    }
}

private func login(_ title: String, password: String) -> VaultItem {
    VaultItem(title: title, content: .login(Login(username: "alice", password: password, urls: ["example.com"])))
}

private func passwordOf(_ item: VaultItem) -> String? {
    if case .login(let login) = item.content { login.password } else { nil }
}

/// Device A rotates the vault key while device B has changes it hasn't uploaded.
@Suite struct RotationUnsentEditTests {
    let a: VaultDatabase
    let b: VaultDatabase
    let sessionA: VaultSession
    let sessionB: VaultSession

    init() throws {
        a = try VaultDatabase.inMemory()
        b = try VaultDatabase.inMemory()
        sessionA = makeSession(a)
        sessionB = makeSession(b)
    }

    private func sync(_ from: VaultDatabase, to: VaultDatabase) throws {
        let sender = SyncChangeHandler(database: from)
        let records = try sender.pendingUploads().records.compactMap { try sender.recordToSend($0) }
        try SyncChangeHandler(database: to).applyFetched(records)
        try from.removePendingChanges(from.pendingChanges())
    }

    private func sharedLogin() async throws -> VaultItem {
        _ = try await sessionA.createVault(password: password)
        let bank = try await sessionA.save(login("Bank", password: "old"))
        try sync(a, to: b)
        try await sessionB.unlock(password: password)
        return bank
    }

    private func editOffline(_ id: UUID) async throws {
        var edit = try await sessionB.item(id: id)
        edit.content = .login(Login(username: "alice", password: "offline", urls: ["example.com"]))
        try await sessionB.save(edit)
        try await sessionB.save(login("Created offline", password: "fresh"))
    }

    private func retiredCount() async throws -> Int {
        let vaultID = try #require(await sessionB.vaultID())
        return try b.retiredHeaders(vaultID: vaultID).count
    }

    @Test func offlineEditsSurviveAndReachTheOtherDevice() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        _ = try await sessionA.rotateVaultKey(password: password)
        try sync(a, to: b)
        try await sessionB.reload()
        #expect(try await sessionB.state() == .locked)

        try await sessionB.unlock(password: password)
        #expect(try await sessionB.items().map(\.title) == ["Bank", "Created offline"])
        let merged = try await sessionB.item(id: bank.id)
        #expect(passwordOf(merged) == "offline")
        #expect(merged.passwordHistory.map(\.password).contains("old"))
        #expect(try await sessionB.undecryptableItemIDs().isEmpty)
        #expect(try await retiredCount() == 0, "The old wrapped key isn't kept longer than needed")

        try sync(b, to: a)
        try await sessionA.reload()
        #expect(passwordOf(try await sessionA.item(id: bank.id)) == "offline")
        #expect(try await sessionA.items().count == 2)
    }

    @Test func recordsSealedWithTheOldKeyAreNotUploadedAfterARotation() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        _ = try await sessionA.rotateVaultKey(password: password)
        try sync(a, to: b)
        let handler = SyncChangeHandler(database: b)
        for id in try handler.pendingUploads().records {
            #expect(try handler.recordToSend(id) == nil)
        }
        #expect(try b.pendingChanges().count == 2)
    }

    @Test func itemUploadedJustBeforeTheRotationIsSentAgainUnderTheNewKey() async throws {
        _ = try await sharedLogin()
        try await sessionB.save(login("Late", password: "x"))
        try b.removePendingChanges(b.pendingChanges())
        _ = try await sessionA.rotateVaultKey(password: password)
        try sync(a, to: b)
        try await sessionB.unlock(password: password)
        try sync(b, to: a)
        try await sessionA.reload()
        #expect(try await sessionA.items().map(\.title) == ["Bank", "Late"])
    }

    @Test func anItemDeletedAfterTheRotationStaysDeleted() async throws {
        let bank = try await sharedLogin()
        _ = try await sessionA.rotateVaultKey(password: password)
        let header = try #require(try a.headers().first)
        try b.applyRemoteHeader(header, ckSystemFields: nil)
        try await sessionB.unlock(password: password)
        #expect(try await sessionB.items().map(\.title) == ["Bank"])

        try await sessionA.delete(id: bank.id)
        try sync(a, to: b)
        try await sessionB.reload()
        #expect(try await sessionB.items().isEmpty)
    }

    @Test func editsWaitForTheOldPasswordWhenItChangedToo() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        _ = try await sessionA.rotateVaultKey(password: password)
        try await sessionA.changePassword(current: password, new: newPassword)
        try sync(a, to: b)

        try await sessionB.unlock(password: newPassword)
        #expect(passwordOf(try await sessionB.item(id: bank.id)) == "old", "The synced version stays usable meanwhile")
        #expect(try await sessionB.unsentEditCount() == 2)
        await #expect(throws: CryptoError.authenticationFailed) {
            try await sessionB.recoverUnsentEdits(previousPassword: "not the password")
        }
        #expect(try await sessionB.unsentEditCount() == 2)

        try await sessionB.recoverUnsentEdits(previousPassword: password)
        #expect(try await sessionB.unsentEditCount() == 0)
        #expect(passwordOf(try await sessionB.item(id: bank.id)) == "offline")
        #expect(try await sessionB.items().count == 2)
    }

    @Test func recoveryKeyUnlockKeepsEditsForTheNextPasswordUnlock() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        let recovery = try await sessionA.rotateVaultKey(password: password)
        try sync(a, to: b)
        try await sessionB.unlock(recoveryKey: recovery)
        #expect(try await sessionB.unsentEditCount() == 2)

        await sessionB.lock()
        try await sessionB.unlock(password: password)
        #expect(try await sessionB.unsentEditCount() == 0)
        #expect(passwordOf(try await sessionB.item(id: bank.id)) == "offline")
    }

    @Test func discardingUnsentEditsForgetsTheOldKey() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        let recovery = try await sessionA.rotateVaultKey(password: password)
        try sync(a, to: b)
        try await sessionB.unlock(recoveryKey: recovery)
        try await sessionB.discardUnsentEdits()
        #expect(try await sessionB.unsentEditCount() == 0)
        #expect(try await retiredCount() == 0)
    }

    @Test func oldPasswordDoesNotBringTheOldKeyBack() async throws {
        let bank = try await sharedLogin()
        try await editOffline(bank.id)
        _ = try await sessionA.rotateVaultKey(password: password)
        try await sessionA.changePassword(current: password, new: newPassword)
        try sync(a, to: b)
        await sessionB.lock()

        await #expect(throws: VaultSessionError.vaultKeyReplaced) { try await sessionB.unlock(password: password) }
        #expect(try b.headers() == a.headers())
        try await sessionB.unlock(password: newPassword)
        #expect(try await sessionB.unsentEditCount() == 2)
    }

    @Test func thisDevicesKeyCanBeKeptOnPurpose() async throws {
        _ = try await sharedLogin()
        let trusted = try b.headers()
        _ = try await sessionA.rotateVaultKey(password: password)
        try await sessionA.changePassword(current: password, new: newPassword)
        try sync(a, to: b)
        await sessionB.lock()

        await #expect(throws: CryptoError.authenticationFailed) {
            try await sessionB.unlock(password: "not the password", keepingThisDevicesKey: true)
        }
        try await sessionB.unlock(password: password, keepingThisDevicesKey: true)
        #expect(try b.headers() == trusted)
        #expect(try await sessionB.items().map(\.title) == ["Bank"])
    }
}
