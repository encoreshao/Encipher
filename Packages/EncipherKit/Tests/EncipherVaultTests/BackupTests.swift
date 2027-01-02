import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let masterPassword = "correct horse battery"
private let backupPassword = "backup purple hat stand"

private func fastParams() -> KDFParams {
    KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
}

private func makeSession(_ db: VaultDatabase) -> VaultSession {
    VaultSession(database: db, kdfPolicy: fastPolicy) { fastParams() }
}

private let t0 = Date(timeIntervalSince1970: 1_700_000_000.25)

private let sampleItems: [VaultItem] = [
    VaultItem(title: "Bank", content: .login(Login(username: "alice", password: "bank-secret", urls: ["bank.example"])),
              createdAt: t0, modifiedAt: t0),
    VaultItem(title: "Note", content: .secureNote, notes: "note-secret", createdAt: t0, modifiedAt: t0),
    VaultItem(title: "example.com", content: .passkey(PasskeyRecord(
        relyingPartyID: "example.com", credentialID: Data([1, 2, 3]), userHandle: Data([4]),
        username: "alice", privateKey: Data(repeating: 7, count: 32))), createdAt: t0, modifiedAt: t0),
]

private func export(_ items: [VaultItem] = sampleItems, password: String = backupPassword) throws -> Data {
    try VaultBackup.export(.items(items), password: password, kdfParams: fastParams(), policy: fastPolicy,
                           now: Date(timeIntervalSince1970: 1_800_000_000.123))
}

private func mutateEnvelope(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
    var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    change(&json)
    return try JSONSerialization.data(withJSONObject: json)
}

@Suite struct VaultBackupTests {
    @Test func roundTripsAllItemTypes() throws {
        #expect(try VaultBackup.decrypt(export(), password: backupPassword, policy: fastPolicy) == .items(sampleItems))
    }

    @Test func envelopeIsDocumentedJSONWithoutPlaintext() throws {
        let data = try export()
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["format", "version", "createdAt", "kdf", "ciphertext"])
        #expect(json["format"] as? String == "encipher-backup")
        #expect(json["version"] as? Int == 1)
        #expect(json["createdAt"] as? Int == 1_800_000_000_123)
        for secret in ["bank-secret", "note-secret", "alice", "Bank"] {
            #expect(data.range(of: Data(secret.utf8)) == nil)
        }
    }

    @Test func wrongPasswordFails() throws {
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultBackup.decrypt(export(), password: "wrong password", policy: fastPolicy)
        }
    }

    @Test func tamperingWithEnvelopeOrCiphertextFails() throws {
        let data = try export()
        let changedDate = try mutateEnvelope(data) { $0["createdAt"] = 1 }
        let changedCiphertext = try mutateEnvelope(data) { json in
            var bytes = Data(base64Encoded: json["ciphertext"] as! String)!
            bytes[20] ^= 1
            json["ciphertext"] = bytes.base64EncodedString()
        }
        for tampered in [changedDate, changedCiphertext] {
            #expect(throws: CryptoError.authenticationFailed) {
                try VaultBackup.decrypt(tampered, password: backupPassword, policy: fastPolicy)
            }
        }
    }

    @Test func weakenedKDFSettingsAreRejectedByProductionPolicy() throws {
        let weakened = try mutateEnvelope(export()) { json in
            var kdf = json["kdf"] as! [String: Any]
            kdf["opsLimit"] = 1
            json["kdf"] = kdf
        }
        #expect(throws: CryptoError.self) {
            try VaultBackup.decrypt(weakened, password: backupPassword)
        }
    }

    @Test func rejectsOtherFilesAndFutureVersions() throws {
        #expect(throws: VaultBackupError.tooLarge) {
            try VaultBackup.decrypt(Data(count: VaultBackup.maximumFileSize + 1), password: "x", policy: fastPolicy)
        }
        #expect(throws: VaultBackupError.notABackup) {
            try VaultBackup.decrypt(Data(#"{"hello":"world"}"#.utf8), password: "x", policy: fastPolicy)
        }
        let future = try mutateEnvelope(export()) { $0["version"] = 3 }
        #expect(throws: VaultBackupError.unsupportedVersion(3)) {
            try VaultBackup.decrypt(future, password: backupPassword, policy: fastPolicy)
        }
    }
}

@Suite struct SessionBackupTests {
    @Test func exportNeedsMasterPasswordAndStrongBackupPassword() async throws {
        let session = makeSession(try VaultDatabase.inMemory())
        _ = try await session.createVault(password: masterPassword)
        await #expect(throws: CryptoError.authenticationFailed) {
            try await session.exportBackup(masterPassword: "not it at all", backupPassword: backupPassword)
        }
        await #expect(throws: VaultSessionError.passwordTooShort(minimum: 10)) {
            try await session.exportBackup(masterPassword: masterPassword, backupPassword: "short")
        }
    }

    @Test func restoresIntoNewVaultAndSkipsEverythingOnSecondRestore() async throws {
        let source = makeSession(try VaultDatabase.inMemory())
        _ = try await source.createVault(password: masterPassword)
        for item in sampleItems { try await source.save(item) }
        let backup = try await source.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword)

        let target = makeSession(try VaultDatabase.inMemory())
        _ = try await target.createVault(password: "another master pw")
        #expect(try await target.restoreBackup(backup, password: backupPassword) == ImportSummary(imported: 3, duplicates: 0))
        #expect(try await target.restoreBackup(backup, password: backupPassword) == ImportSummary(imported: 0, duplicates: 3))
        #expect(try await target.items().count == 3)
    }

    @Test func restoreNeverOverwritesAnItemThatChangedSinceTheBackup() async throws {
        let session = makeSession(try VaultDatabase.inMemory())
        _ = try await session.createVault(password: masterPassword)
        var bank = try await session.save(sampleItems[0])
        let backup = try await session.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword)

        bank.content = .login(Login(username: "alice", password: "newer-password", urls: ["bank.example"]))
        try await session.save(bank)
        try await session.restoreBackup(backup, password: backupPassword)

        let current = try await session.item(id: bank.id)
        guard case .login(let login) = current.content else { Issue.record("expected login"); return }
        #expect(login.password == "newer-password")
        #expect(try await session.items().count == 2)
    }

    @Test func everyVaultComesBackWithItsNameOrderAndFolders() async throws {
        let source = makeSession(try VaultDatabase.inMemory())
        _ = try await source.createVault(password: masterPassword)
        let main = try #require(await source.vaultID())
        let work = try await source.addVault(named: "Work", colorIndex: 3, website: "work.example")
        let empty = try await source.addVault(named: "Empty", colorIndex: 2)
        try await source.setVaultOrder([work, main, empty])
        var bank = sampleItems[0]
        bank.folder = "Money"
        try await source.save(bank, inVault: work)
        try await source.save(sampleItems[1])
        let backup = try await source.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword)

        let target = makeSession(try VaultDatabase.inMemory())
        _ = try await target.createVault(password: "another master pw")
        #expect(try await target.restoreBackup(backup, password: backupPassword) == ImportSummary(imported: 2, duplicates: 0))
        let restored = try await target.vaults()
        #expect(restored.map(\.name) == ["Work", "Personal", "Empty"])
        #expect(restored.map(\.isMain) == [false, true, false])
        #expect(restored[0].colorIndex == 3)
        #expect(restored[0].website == "work.example")
        #expect(try await target.items(inVault: restored[0].id).map(\.folder) == ["Money"])
        #expect(try await target.items(inVault: restored[1].id).map(\.title) == ["Note"])

        #expect(try await target.restoreBackup(backup, password: backupPassword) == ImportSummary(imported: 0, duplicates: 2))
        #expect(try await target.vaults() == restored)
    }

    @Test func vaultsMatchByIDBeforeNameAndKeepTheirCurrentSettings() async throws {
        let session = makeSession(try VaultDatabase.inMemory())
        _ = try await session.createVault(password: masterPassword)
        let main = try #require(await session.vaultID())
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        try await session.save(sampleItems[0], inVault: work)
        let backup = try await session.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword)

        try await session.updateVault(work, name: "Team", colorIndex: 4)
        try await session.updateVault(main, name: "Home", colorIndex: 5)
        _ = try await session.addVault(named: "Work", colorIndex: 2)
        let before = try await session.vaults()
        #expect(try await session.restoreBackup(backup, password: backupPassword) == ImportSummary(imported: 0, duplicates: 1))
        #expect(try await session.vaults() == before)
    }

    @Test func oneVaultsBackupHoldsOnlyItsItemsAndRestoresIntoTheChosenVault() async throws {
        let session = makeSession(try VaultDatabase.inMemory())
        _ = try await session.createVault(password: masterPassword)
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        let other = try await session.addVault(named: "Other", colorIndex: 1)
        try await session.save(sampleItems[0], inVault: work)
        try await session.save(sampleItems[1])
        let backup = try await session.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword, vaultID: work)
        #expect(try await session.itemsForExport(masterPassword: masterPassword, vaultID: work).map(\.title) == ["Bank"])

        #expect(try await session.restoreBackup(backup, password: backupPassword, intoVault: other) == ImportSummary(imported: 1, duplicates: 0))
        #expect(try await session.items(inVault: other).map(\.title) == ["Bank"])
    }

    @Test func backupsNeverCarryVaultKeys() {
        let profile = VaultProfile(vaultID: UUID(), name: "Work", colorIndex: 0, key: Data(repeating: 7, count: 32))
        #expect(VaultBackup.Vault(profile: profile, isMain: false, items: []).profile.key == nil)
    }
}
