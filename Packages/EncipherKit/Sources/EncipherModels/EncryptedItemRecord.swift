import CryptoKit
import EncipherCrypto
import Foundation

/// What is stored on disk and in CloudKit. Everything user-visible lives inside `payload`.
public struct EncryptedItemRecord: Codable, Equatable, Sendable {
    public let itemID: UUID
    public let vaultID: UUID
    public let keyVersion: Int
    public let formatVersion: Int
    public let payload: Data
    public let isDeleted: Bool
    /// Archived CKRecord system fields (server change tag); nil until first synced.
    public var ckSystemFields: Data?

    public init(
        itemID: UUID,
        vaultID: UUID,
        keyVersion: Int,
        formatVersion: Int,
        payload: Data,
        isDeleted: Bool,
        ckSystemFields: Data? = nil
    ) {
        self.itemID = itemID
        self.vaultID = vaultID
        self.keyVersion = keyVersion
        self.formatVersion = formatVersion
        self.payload = payload
        self.isDeleted = isDeleted
        self.ckSystemFields = ckSystemFields
    }

    public static func tombstone(itemID: UUID, vaultID: UUID, keyVersion: Int) -> EncryptedItemRecord {
        EncryptedItemRecord(
            itemID: itemID,
            vaultID: vaultID,
            keyVersion: keyVersion,
            formatVersion: VaultHeader.currentFormatVersion,
            payload: Data(),
            isDeleted: true,
            ckSystemFields: nil
        )
    }
}

public enum ItemCodecError: Error, Equatable, Sendable {
    case tombstone
    case recordMismatch
}

public enum ItemCodec {
    public static func seal(
        _ item: VaultItem,
        vaultID: UUID,
        keyVersion: Int,
        vaultKey: SymmetricKey
    ) throws -> EncryptedItemRecord {
        let format = VaultHeader.currentFormatVersion
        let plaintext = try encoder.encode(item)
        let aad = AssociatedData.item(vaultID: vaultID, itemID: item.id, keyVersion: keyVersion, formatVersion: format)
        return EncryptedItemRecord(
            itemID: item.id,
            vaultID: vaultID,
            keyVersion: keyVersion,
            formatVersion: format,
            payload: try AEAD.seal(plaintext, key: vaultKey, aad: aad),
            isDeleted: false,
            ckSystemFields: nil
        )
    }

    public static func open(_ record: EncryptedItemRecord, vaultKey: SymmetricKey) throws -> VaultItem {
        guard !record.isDeleted else { throw ItemCodecError.tombstone }
        guard record.formatVersion == VaultHeader.currentFormatVersion else {
            throw CryptoError.unsupportedFormatVersion(record.formatVersion)
        }
        let aad = AssociatedData.item(
            vaultID: record.vaultID,
            itemID: record.itemID,
            keyVersion: record.keyVersion,
            formatVersion: record.formatVersion
        )
        var plaintext = try AEAD.open(record.payload, key: vaultKey, aad: aad)
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        let item = try decoder.decode(VaultItem.self, from: plaintext)
        guard item.id == record.itemID else { throw ItemCodecError.recordMismatch }
        return item
    }

    /// The JSON encoding used for item payloads (dates as whole milliseconds), shared with backups.
    public static func jsonEncoder() -> JSONEncoder { encoder }

    public static func jsonDecoder() -> JSONDecoder { decoder }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Int64((date.timeIntervalSince1970 * 1000).rounded()))
        }
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let milliseconds = try decoder.singleValueContainer().decode(Int64.self)
            return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        }
        return decoder
    }
}
