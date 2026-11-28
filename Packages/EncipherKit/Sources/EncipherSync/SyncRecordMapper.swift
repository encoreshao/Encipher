import CloudKit
import EncipherCrypto
import EncipherModels
import Foundation

/// Translates between local records and CloudKit records. One zone per vault, so a vault
/// can later be shared on its own with `CKShare`.
public enum SyncRecordMapper {
    public enum RecordType {
        public static let header = "VaultHeader"
        public static let item = "VaultItem"
    }

    public enum Identifier: Equatable, Sendable {
        case header(vaultID: UUID)
        case item(vaultID: UUID, itemID: UUID)
    }

    static let zonePrefix = "vault-"
    /// Server-supplied version numbers outside this range are rejected rather than trusted.
    static let validVersions = 1...Int(UInt32.max)
    static let headerRecordName = "header"

    public static func zoneID(vaultID: UUID) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zonePrefix + vaultID.uuidString, ownerName: CKCurrentUserDefaultName)
    }

    public static func vaultID(zoneID: CKRecordZone.ID) -> UUID? {
        guard zoneID.zoneName.hasPrefix(zonePrefix) else { return nil }
        return UUID(uuidString: String(zoneID.zoneName.dropFirst(zonePrefix.count)))
    }

    public static func recordID(_ identifier: Identifier) -> CKRecord.ID {
        switch identifier {
        case .header(let vaultID):
            CKRecord.ID(recordName: headerRecordName, zoneID: zoneID(vaultID: vaultID))
        case .item(let vaultID, let itemID):
            CKRecord.ID(recordName: itemID.uuidString, zoneID: zoneID(vaultID: vaultID))
        }
    }

    public static func identify(_ recordID: CKRecord.ID) -> Identifier? {
        guard let vaultID = vaultID(zoneID: recordID.zoneID) else { return nil }
        if recordID.recordName == headerRecordName {
            return .header(vaultID: vaultID)
        }
        return UUID(uuidString: recordID.recordName).map { .item(vaultID: vaultID, itemID: $0) }
    }

    // MARK: Items

    public static func record(for item: EncryptedItemRecord) -> CKRecord {
        let id = recordID(.item(vaultID: item.vaultID, itemID: item.itemID))
        let record = restore(item.ckSystemFields, expecting: id, type: RecordType.item)
            ?? CKRecord(recordType: RecordType.item, recordID: id)
        record["payload"] = item.payload as NSData
        record["keyVersion"] = item.keyVersion as NSNumber
        record["formatVersion"] = item.formatVersion as NSNumber
        record["isDeleted"] = (item.isDeleted ? 1 : 0) as NSNumber
        return record
    }

    public static func item(from record: CKRecord) -> EncryptedItemRecord? {
        guard record.recordType == RecordType.item,
              case .item(let vaultID, let itemID)? = identify(record.recordID),
              let keyVersion = record["keyVersion"] as? Int,
              let formatVersion = record["formatVersion"] as? Int,
              validVersions.contains(keyVersion), validVersions.contains(formatVersion)
        else { return nil }
        let isDeleted = (record["isDeleted"] as? Int ?? 0) != 0
        return EncryptedItemRecord(
            itemID: itemID,
            vaultID: vaultID,
            keyVersion: keyVersion,
            formatVersion: formatVersion,
            payload: record["payload"] as? Data ?? Data(),
            isDeleted: isDeleted,
            ckSystemFields: systemFields(of: record)
        )
    }

    // MARK: Headers

    public static func record(for header: VaultHeader, systemFields: Data?) throws -> CKRecord {
        let id = recordID(.header(vaultID: header.vaultID))
        let record = restore(systemFields, expecting: id, type: RecordType.header)
            ?? CKRecord(recordType: RecordType.header, recordID: id)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        record["header"] = try encoder.encode(header) as NSData
        record["keyVersion"] = header.keyVersion as NSNumber
        return record
    }

    public static func header(from record: CKRecord) -> VaultHeader? {
        guard record.recordType == RecordType.header,
              case .header(let vaultID)? = identify(record.recordID),
              let data = record["header"] as? Data,
              let header = try? JSONDecoder().decode(VaultHeader.self, from: data),
              header.vaultID == vaultID, header.isWellFormed
        else { return nil }
        return header
    }

    // MARK: System fields

    /// The record's server metadata (including its change tag), without field values.
    public static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    public static func changeTag(of systemFields: Data?) -> String? {
        guard let systemFields, let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)?.recordChangeTag
    }

    static func restore(_ systemFields: Data?, expecting id: CKRecord.ID, type: CKRecord.RecordType) -> CKRecord? {
        guard let systemFields, let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        guard let record = CKRecord(coder: coder), record.recordID == id, record.recordType == type else { return nil }
        return record
    }
}
