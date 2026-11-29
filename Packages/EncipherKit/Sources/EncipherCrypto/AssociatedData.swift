import Foundation

/// AAD binding each ciphertext to where it belongs, so a blob moved to another
/// record, vault, key version or role fails to decrypt.
public struct AssociatedData: Equatable, Sendable {
    public let bytes: Data

    private init(domain: String, vaultID: UUID, itemID: UUID?, keyVersion: Int, formatVersion: Int, extra: Data = Data()) {
        var data = Data("encipher.\(domain)".utf8)
        data.append(0)
        data.append(contentsOf: vaultID.bytes)
        data.append(contentsOf: itemID?.bytes ?? [UInt8](repeating: 0, count: 16))
        data.append(contentsOf: UInt32(clamping: keyVersion).bigEndianBytes)
        data.append(contentsOf: UInt32(clamping: formatVersion).bigEndianBytes)
        data.append(extra)
        bytes = data
    }

    private init(bytes: Data) {
        self.bytes = bytes
    }

    /// `isDeleted` is bound so a live item can't be relabelled as a tombstone or vice versa.
    public static func item(vaultID: UUID, itemID: UUID, keyVersion: Int, formatVersion: Int, isDeleted: Bool = false) -> AssociatedData {
        AssociatedData(
            domain: "item", vaultID: vaultID, itemID: itemID, keyVersion: keyVersion, formatVersion: formatVersion,
            extra: Data([isDeleted ? 1 : 0])
        )
    }

    /// The KDF settings are bound so a header can't pair this wrap with different settings.
    public static func passwordWrap(vaultID: UUID, keyVersion: Int, formatVersion: Int, kdf: KDFParams) -> AssociatedData {
        AssociatedData(
            domain: "wrap.password", vaultID: vaultID, itemID: nil, keyVersion: keyVersion, formatVersion: formatVersion,
            extra: kdf.encodedForAssociatedData
        )
    }

    public static func recoveryWrap(vaultID: UUID, keyVersion: Int, formatVersion: Int) -> AssociatedData {
        AssociatedData(domain: "wrap.recovery", vaultID: vaultID, itemID: nil, keyVersion: keyVersion, formatVersion: formatVersion)
    }

    /// Device-only data that never syncs, such as cached website icons; `name` binds each blob to its file.
    public static func localCache(vaultID: UUID, keyVersion: Int, name: String) -> AssociatedData {
        AssociatedData(
            domain: "cache.local", vaultID: vaultID, itemID: nil, keyVersion: keyVersion, formatVersion: 1,
            extra: Data(name.utf8)
        )
    }

    /// Binds a backup's ciphertext to its envelope: format version, KDF settings and creation
    /// time, so none can be altered without decryption failing.
    public static func backup(version: Int, kdf: KDFParams, createdAtMilliseconds: Int64) -> AssociatedData {
        var data = Data("encipher.backup".utf8)
        data.append(0)
        data.append(contentsOf: UInt32(clamping: version).bigEndianBytes)
        data.append(Data(kdf.algorithm.rawValue.utf8))
        data.append(0)
        data.append(kdf.salt)
        data.append(contentsOf: UInt32(clamping: kdf.opsLimit).bigEndianBytes)
        data.append(contentsOf: UInt32(clamping: kdf.memLimitBytes).bigEndianBytes)
        data.append(contentsOf: withUnsafeBytes(of: createdAtMilliseconds.bigEndian) { Array($0) })
        return AssociatedData(bytes: data)
    }
}

extension KDFParams {
    /// algorithm 0x00 | salt length (u32) | salt | ops (u32) | memory (u32)
    var encodedForAssociatedData: Data {
        var data = Data(algorithm.rawValue.utf8)
        data.append(0)
        data.append(contentsOf: UInt32(clamping: salt.count).bigEndianBytes)
        data.append(salt)
        data.append(contentsOf: UInt32(clamping: opsLimit).bigEndianBytes)
        data.append(contentsOf: UInt32(clamping: memLimitBytes).bigEndianBytes)
        return data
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
