import CryptoKit
import Foundation
import Testing
@testable import EncipherCrypto

let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))

func fastParams() throws -> KDFParams {
    KDFParams(salt: Data(try RandomBytes.generate(count: 16)), opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
}

func hex(_ data: some Sequence<UInt8>) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func bytes(_ key: SymmetricKey) -> Data {
    key.withUnsafeBytes { Data($0) }
}

@Suite struct PasswordKDFTests {
    @Test func matchesReferenceArgon2idVector() throws {
        let params = KDFParams(salt: Data(0..<16), opsLimit: 2, memLimitBytes: 8 * 1024 * 1024)
        let key = try PasswordKDF.deriveKey(password: SecretBytes(password: "correct horse battery staple"), params: params, policy: fastPolicy)
        #expect(hex(bytes(key)) == "a891dd91a3d123add6ea78ceedcc94a7f1dc1e4ca480e57e6f240a113662ea2f")
    }

    @Test func normalisesUnicodeSoBothPlatformsDeriveTheSameKey() throws {
        let params = try fastParams()
        let composed = try PasswordKDF.deriveKey(password: SecretBytes(password: "caf\u{E9}"), params: params, policy: fastPolicy)
        let decomposed = try PasswordKDF.deriveKey(password: SecretBytes(password: "cafe\u{301}"), params: params, policy: fastPolicy)
        #expect(bytes(composed) == bytes(decomposed))
    }

    @Test func productionPolicyRejectsWeakOrOversizedParams() throws {
        let salt = Data(repeating: 1, count: 16)
        let weak = KDFParams(salt: salt, opsLimit: 1, memLimitBytes: 64 * 1024 * 1024)
        let tiny = KDFParams(salt: salt, opsLimit: 3, memLimitBytes: 8 * 1024 * 1024)
        let huge = KDFParams(salt: salt, opsLimit: 3, memLimitBytes: 1024 * 1024 * 1024)
        let shortSalt = KDFParams(salt: Data(repeating: 1, count: 8), opsLimit: 3, memLimitBytes: 64 * 1024 * 1024)
        for params in [weak, tiny, huge, shortSalt] {
            #expect(throws: CryptoError.self) {
                try PasswordKDF.deriveKey(password: SecretBytes(password: "pw"), params: params)
            }
        }
    }

    @Test func productionDefaultsSatisfyProductionPolicy() throws {
        let params = try KDFParams.generateDefault()
        _ = try PasswordKDF.deriveKey(password: SecretBytes(password: "pw"), params: params)
    }
}

@Suite struct AEADTests {
    let key = SymmetricKey(size: .bits256)
    let aad = AssociatedData.item(vaultID: UUID(), itemID: UUID(), keyVersion: 1, formatVersion: 1)

    @Test func roundTrips() throws {
        let sealed = try AEAD.seal(Data("secret".utf8), key: key, aad: aad)
        #expect(sealed.count == 6 + 28)
        #expect(try AEAD.open(sealed, key: key, aad: aad) == Data("secret".utf8))
    }

    @Test func usesFreshNonceEachTime() throws {
        let a = try AEAD.seal(Data("same".utf8), key: key, aad: aad)
        let b = try AEAD.seal(Data("same".utf8), key: key, aad: aad)
        #expect(a != b)
    }

    @Test func rejectsTamperedCiphertext() throws {
        var sealed = try AEAD.seal(Data("secret".utf8), key: key, aad: aad)
        sealed[14] ^= 0x01
        #expect(throws: CryptoError.authenticationFailed) { try AEAD.open(sealed, key: key, aad: aad) }
    }

    @Test func rejectsWrongAssociatedData() throws {
        let sealed = try AEAD.seal(Data("secret".utf8), key: key, aad: aad)
        let other = AssociatedData.item(vaultID: UUID(), itemID: UUID(), keyVersion: 1, formatVersion: 1)
        #expect(throws: CryptoError.authenticationFailed) { try AEAD.open(sealed, key: key, aad: other) }
    }

    @Test func rejectsTruncatedInput() {
        #expect(throws: CryptoError.malformedCiphertext) { try AEAD.open(Data(count: 10), key: key, aad: aad) }
    }

    @Test func associatedDataSeparatesDomainsVersionsSettingsAndDeletion() throws {
        let vault = UUID()
        let item = UUID()
        let kdf = try fastParams()
        let otherKDF = try fastParams()
        let all = [
            AssociatedData.passwordWrap(vaultID: vault, keyVersion: 1, formatVersion: 1, kdf: kdf),
            AssociatedData.passwordWrap(vaultID: vault, keyVersion: 1, formatVersion: 1, kdf: otherKDF),
            AssociatedData.recoveryWrap(vaultID: vault, keyVersion: 1, formatVersion: 1),
            AssociatedData.passwordWrap(vaultID: vault, keyVersion: 2, formatVersion: 1, kdf: kdf),
            AssociatedData.passwordWrap(vaultID: vault, keyVersion: 1, formatVersion: 2, kdf: kdf),
            AssociatedData.item(vaultID: vault, itemID: item, keyVersion: 1, formatVersion: 1, isDeleted: false),
            AssociatedData.item(vaultID: vault, itemID: item, keyVersion: 1, formatVersion: 1, isDeleted: true),
        ]
        #expect(Set(all.map { $0.bytes }).count == all.count)
    }

    @Test func outOfRangeVersionsDoNotCrash() {
        _ = AssociatedData.item(vaultID: UUID(), itemID: UUID(), keyVersion: -1, formatVersion: Int.max)
        _ = AssociatedData.recoveryWrap(vaultID: UUID(), keyVersion: Int.min, formatVersion: 1)
    }
}

@Suite struct RecoveryKeyTests {
    @Test func displayStringRoundTrips() throws {
        let key = try RecoveryKey.generate()
        let display = key.displayString
        #expect(display.count == 32 + 7)
        #expect(display.split(separator: "-").allSatisfy { $0.count == 4 })
        #expect(try RecoveryKey(displayString: display).displayString == display)
    }

    @Test func acceptsLowercaseSpacesAndLookalikes() throws {
        let display = try RecoveryKey.generate().displayString
        let messy = display.lowercased().replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "0", with: "o")
            .replacingOccurrences(of: "1", with: "l")
        #expect(try RecoveryKey(displayString: messy).displayString == display)
    }

    @Test func detectsSingleCharacterTypo() throws {
        let display = try RecoveryKey.generate().displayString
        var chars = Array(display)
        chars[0] = chars[0] == "A" ? "B" : "A"
        #expect(throws: CryptoError.invalidRecoveryKey) { try RecoveryKey(displayString: String(chars)) }
    }

    @Test func rejectsWrongLengthAndBadSymbols() {
        #expect(throws: CryptoError.invalidRecoveryKey) { try RecoveryKey(displayString: "ABCD-EFGH") }
        #expect(throws: CryptoError.invalidRecoveryKey) { try RecoveryKey(displayString: String(repeating: "U", count: 32)) }
    }
}

@Suite struct VaultKeyringTests {
    func makeVault(_ password: String = "correct horse") throws -> NewVault {
        try VaultKeyring.createVault(password: SecretBytes(password: password), kdfParams: fastParams(), policy: fastPolicy)
    }

    @Test func unlocksWithPassword() throws {
        let vault = try makeVault()
        let key = try VaultKeyring.unlock(vault.header, password: SecretBytes(password: "correct horse"), policy: fastPolicy)
        #expect(bytes(key) == bytes(vault.vaultKey))
    }

    @Test func rejectsWrongPassword() throws {
        let vault = try makeVault()
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.unlock(vault.header, password: SecretBytes(password: "wrong"), policy: fastPolicy)
        }
    }

    @Test func unlocksWithRecoveryKeyFromDisplayString() throws {
        let vault = try makeVault()
        let typed = try RecoveryKey(displayString: vault.recoveryKey.displayString)
        #expect(bytes(try VaultKeyring.unlock(vault.header, recoveryKey: typed)) == bytes(vault.vaultKey))
    }

    @Test func rejectsAnotherVaultsRecoveryKey() throws {
        let vault = try makeVault()
        let other = try makeVault()
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.unlock(vault.header, recoveryKey: other.recoveryKey)
        }
    }

    @Test func changePasswordKeepsVaultKeyAndRecovery() throws {
        let vault = try makeVault()
        let header = try VaultKeyring.changePassword(
            vault.header, vaultKey: vault.vaultKey,
            newPassword: SecretBytes(password: "new password"),
            newKDFParams: fastParams(), policy: fastPolicy
        )
        #expect(header.kdf.salt != vault.header.kdf.salt)
        #expect(bytes(try VaultKeyring.unlock(header, password: SecretBytes(password: "new password"), policy: fastPolicy)) == bytes(vault.vaultKey))
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.unlock(header, password: SecretBytes(password: "correct horse"), policy: fastPolicy)
        }
        #expect(bytes(try VaultKeyring.unlock(header, recoveryKey: vault.recoveryKey)) == bytes(vault.vaultKey))
    }

    @Test func changePasswordRefusesForeignVaultKey() throws {
        let vault = try makeVault()
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.changePassword(
                vault.header, vaultKey: SymmetricKey(size: .bits256),
                newPassword: SecretBytes(password: "x"), newKDFParams: fastParams(), policy: fastPolicy
            )
        }
    }

    @Test func regeneratingRecoveryKeyRevokesTheOldOne() throws {
        let vault = try makeVault()
        let (header, newKey) = try VaultKeyring.regenerateRecoveryKey(vault.header, vaultKey: vault.vaultKey)
        #expect(bytes(try VaultKeyring.unlock(header, recoveryKey: newKey)) == bytes(vault.vaultKey))
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.unlock(header, recoveryKey: vault.recoveryKey)
        }
    }

    @Test func rejectsHeaderWithSwappedWrap() throws {
        let vault = try makeVault()
        let other = try makeVault()
        let forged = VaultHeader(
            vaultID: vault.header.vaultID,
            formatVersion: vault.header.formatVersion,
            keyVersion: vault.header.keyVersion,
            revision: vault.header.revision,
            kdf: other.header.kdf,
            passwordWrappedVK: other.header.passwordWrappedVK,
            recoveryWrappedVK: vault.header.recoveryWrappedVK,
            vaultKeyCheck: vault.header.vaultKeyCheck
        )
        #expect(throws: CryptoError.authenticationFailed) {
            try VaultKeyring.unlock(forged, password: SecretBytes(password: "correct horse"), policy: fastPolicy)
        }
    }

    private func modified(_ header: VaultHeader, _ change: (inout [String: Any]) -> Void) throws -> VaultHeader {
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(header)) as? [String: Any])
        change(&json)
        return try JSONDecoder().decode(VaultHeader.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func everyHeaderChangeBumpsRevision() throws {
        let vault = try makeVault()
        #expect(vault.header.revision == 1)
        let changed = try VaultKeyring.changePassword(
            vault.header, vaultKey: vault.vaultKey, newPassword: SecretBytes(password: "new password"),
            newKDFParams: fastParams(), policy: fastPolicy
        )
        let (regenerated, _) = try VaultKeyring.regenerateRecoveryKey(changed, vaultKey: vault.vaultKey)
        #expect(changed.revision == 2)
        #expect(regenerated.revision == 3)
        #expect(regenerated.isNewer(than: changed))
        #expect(!vault.header.isNewer(than: regenerated))
    }

    @Test func headerCheckCoversEveryField() throws {
        let vault = try makeVault()
        let changed = try VaultKeyring.changePassword(
            vault.header, vaultKey: vault.vaultKey, newPassword: SecretBytes(password: "new password"),
            newKDFParams: fastParams(), policy: fastPolicy
        )
        let tamperings: [VaultHeader] = [
            // An old header replayed with a raised revision to look newer.
            try modified(vault.header) { $0["revision"] = 9 },
            // Old (possibly leaked) password wrap combined with the current header's check.
            try modified(changed) { json in
                json["passwordWrappedVK"] = vault.header.passwordWrappedVK.base64EncodedString()
                json["kdf"] = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(vault.header.kdf))
            },
        ]
        for header in tamperings {
            #expect(throws: CryptoError.authenticationFailed) {
                try VaultKeyring.verifyVaultKey(vault.vaultKey, against: header)
            }
        }
    }

    @Test func malformedHeaderIsRejectedNotCrashed() throws {
        let vault = try makeVault()
        for version in [-1, 0, Int(UInt32.max) + 1] {
            let malformed = try modified(vault.header) { $0["keyVersion"] = version }
            #expect(!malformed.isWellFormed)
            #expect(throws: CryptoError.authenticationFailed) {
                try VaultKeyring.unlock(malformed, password: SecretBytes(password: "correct horse"), policy: fastPolicy)
            }
        }
    }

    @Test func rejectsUnknownFormatVersion() throws {
        let vault = try makeVault()
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(vault.header)) as? [String: Any])
        json["formatVersion"] = 99
        let future = try JSONDecoder().decode(VaultHeader.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(throws: CryptoError.unsupportedFormatVersion(99)) {
            try VaultKeyring.unlock(future, password: SecretBytes(password: "correct horse"), policy: fastPolicy)
        }
    }

    @Test func headerSurvivesCodableRoundTrip() throws {
        let vault = try makeVault()
        let decoded = try JSONDecoder().decode(VaultHeader.self, from: JSONEncoder().encode(vault.header))
        #expect(decoded == vault.header)
        #expect(bytes(try VaultKeyring.unlock(decoded, password: SecretBytes(password: "correct horse"), policy: fastPolicy)) == bytes(vault.vaultKey))
    }
}
