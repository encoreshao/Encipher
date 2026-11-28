import Foundation

/// AAD binding each ciphertext to where it belongs, so a blob moved to another
/// record, vault, key version or role fails to decrypt.
public struct AssociatedData: Equatable, Sendable {
    public let bytes: Data

    private init(domain: String, vaultID: UUID, itemID: UUID?, keyVersion: Int, formatVersion: Int) {
        var data = Data("encipher.\(domain)".utf8)
        data.append(0)
        data.append(contentsOf: vaultID.bytes)
        data.append(contentsOf: itemID?.bytes ?? [UInt8](repeating: 0, count: 16))
        data.append(contentsOf: UInt32(keyVersion).bigEndianBytes)
        data.append(contentsOf: UInt32(formatVersion).bigEndianBytes)
        bytes = data
    }

    public static func item(vaultID: UUID, itemID: UUID, keyVersion: Int, formatVersion: Int) -> AssociatedData {
        AssociatedData(domain: "item", vaultID: vaultID, itemID: itemID, keyVersion: keyVersion, formatVersion: formatVersion)
    }

    public static func passwordWrap(vaultID: UUID, keyVersion: Int, formatVersion: Int) -> AssociatedData {
        AssociatedData(domain: "wrap.password", vaultID: vaultID, itemID: nil, keyVersion: keyVersion, formatVersion: formatVersion)
    }

    public static func recoveryWrap(vaultID: UUID, keyVersion: Int, formatVersion: Int) -> AssociatedData {
        AssociatedData(domain: "wrap.recovery", vaultID: vaultID, itemID: nil, keyVersion: keyVersion, formatVersion: formatVersion)
    }

    /// Binds a backup's ciphertext to its envelope: format version, KDF settings and creation
    /// time, so none can be altered without decryption failing.
    public static func backup(version: Int, kdf: KDFParams, createdAtMilliseconds: Int64) -> AssociatedData {
        var data = Data("encipher.backup".utf8)
        data.append(0)
        data.append(contentsOf: UInt32(version).bigEndianBytes)
        data.append(Data(kdf.algorithm.rawValue.utf8))
        data.append(0)
        data.append(kdf.salt)
        data.append(contentsOf: UInt32(kdf.opsLimit).bigEndianBytes)
        data.append(contentsOf: UInt32(kdf.memLimitBytes).bigEndianBytes)
        data.append(contentsOf: withUnsafeBytes(of: createdAtMilliseconds.bigEndian) { Array($0) })
        return AssociatedData(bytes: data)
    }

    private init(bytes: Data) {
        self.bytes = bytes
    }
}

extension UUID {
    var bytes: [UInt8] {
        withUnsafeBytes(of: uuid) { Array($0) }
    }
}

extension UInt32 {
    var bigEndianBytes: [UInt8] {
        withUnsafeBytes(of: bigEndian) { Array($0) }
    }
}
