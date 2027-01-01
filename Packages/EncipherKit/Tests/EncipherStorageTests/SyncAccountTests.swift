import EncipherCrypto
import Foundation
import Testing
@testable import EncipherStorage

@Suite struct SyncAccountTests {
    let db: VaultDatabase

    init() throws { db = try VaultDatabase.inMemory() }

    private func addVault() throws {
        let params = KDFParams(salt: Data(repeating: 1, count: 16), opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
        let policy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
        try db.saveHeader(VaultKeyring.createVault(password: SecretBytes(password: "pw"), kdfParams: params, policy: policy).header)
    }

    @Test func aDifferentAccountPausesSyncUntilChosen() throws {
        try addVault()
        #expect(try db.accountSignedIn("first"))
        #expect(try db.accountSignedIn("first"))
        #expect(try !db.accountSignedIn("second"))
        #expect(try db.syncAccount() == "first")
        #expect(try db.pausedSyncAccount() == "second")

        try db.setSyncAccount("second")
        #expect(try db.pausedSyncAccount() == nil)
        #expect(try db.accountSignedIn("second"))
    }

    @Test func accountFromBeforeItWasRecordedIsLearnedAtSignOut() throws {
        try addVault()
        try db.accountSignedOut("first")
        #expect(try !db.accountSignedIn("second"))
    }

    @Test func anyAccountIsFineWithoutAVault() throws {
        #expect(try db.accountSignedIn("first"))
        #expect(try db.accountSignedIn("second"))
        #expect(try db.syncAccount() == "second")
    }
}
