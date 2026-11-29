import CryptoKit
import EncipherCrypto
import Foundation
import Testing
@testable import EncipherModels

@Suite struct ItemCodecTests {
    let vaultID = UUID()
    let key = SymmetricKey(size: .bits256)

    static let samples: [ItemContent] = [
        .login(Login(username: "alice", password: "hunter2", urls: ["https://example.com"],
                     totp: TOTPConfig(secret: Data("12345678901234567890".utf8)))),
        .passkey(PasskeyRecord(relyingPartyID: "example.com", credentialID: Data([1, 2, 3]),
                               userHandle: Data([4, 5]), username: "alice", privateKey: Data(repeating: 7, count: 32))),
        .secureNote,
        .card(Card(cardholderName: "Alice", number: "4111111111111111", expiryMonth: 12, expiryYear: 2030, securityCode: "123")),
        .identity(Identity(fullName: "Alice Example", email: "alice@example.com")),
    ]

    @Test(arguments: samples)
    func roundTripsEveryContentType(content: ItemContent) throws {
        let item = VaultItem(
            title: "Example",
            content: content,
            folder: "Work",
            tags: ["work"],
            customFields: [CustomField(label: "PIN", value: "0000", isConcealed: true)],
            passwordHistory: [PasswordHistoryEntry(password: "old", retiredAt: Date(timeIntervalSince1970: 1_700_000_000.25))],
            createdAt: Date(timeIntervalSince1970: 1_700_000_000.5),
            modifiedAt: Date(timeIntervalSince1970: 1_700_000_100.75)
        )
        let record = try ItemCodec.seal(item, vaultID: vaultID, keyVersion: 1, vaultKey: key)
        #expect(try ItemCodec.open(record, vaultKey: key) == item)
    }

    @Test func payloadContainsNoPlaintext() throws {
        let item = VaultItem(title: "MyBankTitle", content: .login(Login(username: "alice-user", password: "hunter2-secret")))
        let record = try ItemCodec.seal(item, vaultID: vaultID, keyVersion: 1, vaultKey: key)
        for needle in ["MyBankTitle", "alice-user", "hunter2-secret"] {
            #expect(record.payload.range(of: Data(needle.utf8)) == nil)
        }
    }

    @Test func rejectsPayloadMovedToAnotherRecord() throws {
        let bank = try ItemCodec.seal(VaultItem(title: "Bank", content: .secureNote), vaultID: vaultID, keyVersion: 1, vaultKey: key)
        let shop = try ItemCodec.seal(VaultItem(title: "Shop", content: .secureNote), vaultID: vaultID, keyVersion: 1, vaultKey: key)
        let swapped = EncryptedItemRecord(
            itemID: shop.itemID, vaultID: vaultID, keyVersion: 1,
            formatVersion: shop.formatVersion, payload: bank.payload, isDeleted: false
        )
        #expect(throws: CryptoError.authenticationFailed) { try ItemCodec.open(swapped, vaultKey: key) }
    }

    @Test func rejectsRecordRelabelledToAnotherVaultOrKeyVersion() throws {
        let record = try ItemCodec.seal(VaultItem(title: "x", content: .secureNote), vaultID: vaultID, keyVersion: 1, vaultKey: key)
        let otherVault = EncryptedItemRecord(itemID: record.itemID, vaultID: UUID(), keyVersion: 1,
                                             formatVersion: record.formatVersion, payload: record.payload, isDeleted: false)
        let otherVersion = EncryptedItemRecord(itemID: record.itemID, vaultID: vaultID, keyVersion: 2,
                                               formatVersion: record.formatVersion, payload: record.payload, isDeleted: false)
        #expect(throws: CryptoError.authenticationFailed) { try ItemCodec.open(otherVault, vaultKey: key) }
        #expect(throws: CryptoError.authenticationFailed) { try ItemCodec.open(otherVersion, vaultKey: key) }
    }

    @Test func rejectsWrongKey() throws {
        let record = try ItemCodec.seal(VaultItem(title: "x", content: .secureNote), vaultID: vaultID, keyVersion: 1, vaultKey: key)
        #expect(throws: CryptoError.authenticationFailed) {
            try ItemCodec.open(record, vaultKey: SymmetricKey(size: .bits256))
        }
    }

    @Test func tombstonesAreSealedAndAuthenticated() throws {
        let itemID = UUID()
        let deletedAt = Date(timeIntervalSince1970: 1_800_000_000.5)
        let tombstone = try ItemCodec.sealTombstone(
            itemID: itemID, vaultID: vaultID, keyVersion: 1, revision: 4, deletedAt: deletedAt, vaultKey: key
        )
        #expect(tombstone.isDeleted)
        #expect(try ItemCodec.openAny(tombstone, vaultKey: key) == .tombstone(Tombstone(revision: 4, deletedAt: deletedAt)))
        #expect(throws: ItemCodecError.tombstone) { try ItemCodec.open(tombstone, vaultKey: key) }

        let forged = EncryptedItemRecord(itemID: itemID, vaultID: vaultID, keyVersion: 1, formatVersion: 1,
                                         payload: Data(), isDeleted: true)
        #expect(throws: CryptoError.self) { try ItemCodec.openAny(forged, vaultKey: key) }
    }

    @Test func liveItemCannotBeRelabelledAsDeleted() throws {
        let record = try ItemCodec.seal(VaultItem(title: "x", content: .secureNote), vaultID: vaultID, keyVersion: 1, vaultKey: key)
        let relabelled = EncryptedItemRecord(itemID: record.itemID, vaultID: vaultID, keyVersion: 1,
                                             formatVersion: record.formatVersion, payload: record.payload, isDeleted: true)
        #expect(throws: CryptoError.authenticationFailed) { try ItemCodec.openAny(relabelled, vaultKey: key) }
    }
}
