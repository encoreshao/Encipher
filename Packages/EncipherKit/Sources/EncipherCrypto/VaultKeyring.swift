import CryptoKit
import Foundation

/// Synced per-vault record holding everything needed to recover the vault key on a new device.
public struct VaultHeader: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let vaultID: UUID
    public let formatVersion: Int
    public let keyVersion: Int
    /// Increases with every change (password, recovery key, rotation). Lets devices refuse
    /// an older header replayed by the sync server.
    public let revision: Int
    public let kdf: KDFParams
    public let passwordWrappedVK: Data
    public let recoveryWrappedVK: Data
    /// HMAC under the vault key over every other field. Proves the header was produced by
    /// someone holding the vault key and that no field was swapped or replayed from another header.
    public let vaultKeyCheck: Data

    /// Structural sanity for headers arriving from storage or the network.
    public var isWellFormed: Bool {
        let range = 1...Int(UInt32.max)
        return range.contains(formatVersion) && range.contains(keyVersion) && range.contains(revision)
            && kdf.salt.count == KDFParams.saltLength && vaultKeyCheck.count == 32
    }

    /// Ordering used to reject rollbacks: key rotations first, then other changes.
    public func isNewer(than other: VaultHeader) -> Bool {
        (keyVersion, revision) > (other.keyVersion, other.revision)
    }
}

public struct NewVault: Sendable {
    public let header: VaultHeader
    public let vaultKey: SymmetricKey
    public let recoveryKey: RecoveryKey
}

public enum VaultKeyring {
    public static func createVault(
        password: SecretBytes,
        kdfParams: KDFParams? = nil,
        policy: KDFPolicy = .production
    ) throws -> NewVault {
        let vaultID = UUID()
        let vaultKey = SymmetricKey(size: .bits256)
        let recoveryKey = try RecoveryKey.generate()
        let params = try kdfParams ?? KDFParams.generateDefault()
        let header = try makeHeader(
            vaultID: vaultID, keyVersion: 1, revision: 1, kdf: params,
            password: .wrap(with: PasswordKDF.deriveKey(password: password, params: params, policy: policy)),
            recovery: .wrap(with: recoveryKey), vaultKey: vaultKey
        )
        return NewVault(header: header, vaultKey: vaultKey, recoveryKey: recoveryKey)
    }

    public static func unlock(
        _ header: VaultHeader,
        password: SecretBytes,
        policy: KDFPolicy = .production
    ) throws -> SymmetricKey {
        try checkFormat(header)
        let mek = try PasswordKDF.deriveKey(password: password, params: header.kdf, policy: policy)
        let vaultKey = try unwrap(header.passwordWrappedVK, with: mek, aad: passwordAAD(header.vaultID, header.keyVersion, header.kdf))
        try verify(vaultKey, against: header)
        return vaultKey
    }

    public static func unlock(_ header: VaultHeader, recoveryKey: RecoveryKey) throws -> SymmetricKey {
        try checkFormat(header)
        let vaultKey = try unwrap(
            header.recoveryWrappedVK,
            with: recoveryKey.wrappingKey(vaultID: header.vaultID),
            aad: recoveryAAD(header.vaultID, header.keyVersion)
        )
        try verify(vaultKey, against: header)
        return vaultKey
    }

    /// Re-wraps the existing vault key. Anyone holding the old password and an old header copy
    /// can still unwrap it; use vault-key rotation when the old password is compromised.
    public static func changePassword(
        _ header: VaultHeader,
        vaultKey: SymmetricKey,
        newPassword: SecretBytes,
        newKDFParams: KDFParams? = nil,
        policy: KDFPolicy = .production
    ) throws -> VaultHeader {
        try checkFormat(header)
        try verify(vaultKey, against: header)
        let params = try newKDFParams ?? KDFParams.generateDefault()
        return try makeHeader(
            vaultID: header.vaultID, keyVersion: header.keyVersion, revision: header.revision + 1, kdf: params,
            password: .wrap(with: PasswordKDF.deriveKey(password: newPassword, params: params, policy: policy)),
            recovery: .keep(header.recoveryWrappedVK), vaultKey: vaultKey
        )
    }

    /// Issues a new recovery key; the old one stops working. The password wrap is kept as is.
    public static func regenerateRecoveryKey(
        _ header: VaultHeader,
        vaultKey: SymmetricKey
    ) throws -> (header: VaultHeader, recoveryKey: RecoveryKey) {
        try checkFormat(header)
        try verify(vaultKey, against: header)
        let recoveryKey = try RecoveryKey.generate()
        let updated = try makeHeader(
            vaultID: header.vaultID, keyVersion: header.keyVersion, revision: header.revision + 1, kdf: header.kdf,
            password: .keep(header.passwordWrappedVK),
            recovery: .wrap(with: recoveryKey), vaultKey: vaultKey
        )
        return (updated, recoveryKey)
    }

    /// Fresh vault key and recovery key under the same vault ID, with `keyVersion + 1`.
    /// The caller must re-encrypt every item with the returned key.
    public static func rotateVaultKey(
        _ header: VaultHeader,
        currentVaultKey: SymmetricKey,
        password: SecretBytes,
        newKDFParams: KDFParams? = nil,
        policy: KDFPolicy = .production
    ) throws -> NewVault {
        try checkFormat(header)
        try verify(currentVaultKey, against: header)
        _ = try unlock(header, password: password, policy: policy)

        let vaultKey = SymmetricKey(size: .bits256)
        let recoveryKey = try RecoveryKey.generate()
        let params = try newKDFParams ?? KDFParams.generateDefault()
        let rotated = try makeHeader(
            vaultID: header.vaultID, keyVersion: header.keyVersion + 1, revision: header.revision + 1, kdf: params,
            password: .wrap(with: PasswordKDF.deriveKey(password: password, params: params, policy: policy)),
            recovery: .wrap(with: recoveryKey), vaultKey: vaultKey
        )
        return NewVault(header: rotated, vaultKey: vaultKey, recoveryKey: recoveryKey)
    }

    /// Confirms a key obtained another way (e.g. biometric unwrap) belongs to this header,
    /// and that the header itself is authentic.
    public static func verifyVaultKey(_ vaultKey: SymmetricKey, against header: VaultHeader) throws {
        try checkFormat(header)
        try verify(vaultKey, against: header)
    }

    // MARK: Private

    private enum Wrap<Key> {
        case wrap(with: Key)
        case keep(Data)
    }

    private static func makeHeader(
        vaultID: UUID,
        keyVersion: Int,
        revision: Int,
        kdf: KDFParams,
        password: Wrap<SymmetricKey>,
        recovery: Wrap<RecoveryKey>,
        vaultKey: SymmetricKey
    ) throws -> VaultHeader {
        let format = VaultHeader.currentFormatVersion
        let passwordWrap = switch password {
        case .wrap(let key): try wrap(vaultKey, with: key, aad: passwordAAD(vaultID, keyVersion, kdf))
        case .keep(let wrapped): wrapped
        }
        let recoveryWrap = switch recovery {
        case .wrap(let key): try wrap(vaultKey, with: key.wrappingKey(vaultID: vaultID), aad: recoveryAAD(vaultID, keyVersion))
        case .keep(let wrapped): wrapped
        }
        let unsigned = VaultHeader(
            vaultID: vaultID, formatVersion: format, keyVersion: keyVersion, revision: revision, kdf: kdf,
            passwordWrappedVK: passwordWrap, recoveryWrappedVK: recoveryWrap, vaultKeyCheck: Data()
        )
        return VaultHeader(
            vaultID: vaultID, formatVersion: format, keyVersion: keyVersion, revision: revision, kdf: kdf,
            passwordWrappedVK: passwordWrap, recoveryWrappedVK: recoveryWrap,
            vaultKeyCheck: Data(HMAC<SHA256>.authenticationCode(for: authenticatedBytes(unsigned), using: vaultKey))
        )
    }

    private static func checkFormat(_ header: VaultHeader) throws {
        guard header.formatVersion == VaultHeader.currentFormatVersion else {
            throw CryptoError.unsupportedFormatVersion(header.formatVersion)
        }
        guard header.isWellFormed else { throw CryptoError.authenticationFailed }
    }

    private static func verify(_ vaultKey: SymmetricKey, against header: VaultHeader) throws {
        guard HMAC<SHA256>.isValidAuthenticationCode(header.vaultKeyCheck, authenticating: authenticatedBytes(header), using: vaultKey) else {
            throw CryptoError.authenticationFailed
        }
    }

    /// Every header field except the check itself, length-prefixed where variable.
    private static func authenticatedBytes(_ header: VaultHeader) -> Data {
        var data = Data("encipher.header.v1".utf8)
        data.append(0)
        data.append(contentsOf: header.vaultID.bytes)
        data.append(contentsOf: UInt32(clamping: header.formatVersion).bigEndianBytes)
        data.append(contentsOf: UInt32(clamping: header.keyVersion).bigEndianBytes)
        data.append(contentsOf: UInt32(clamping: header.revision).bigEndianBytes)
        data.append(header.kdf.encodedForAssociatedData)
        for blob in [header.passwordWrappedVK, header.recoveryWrappedVK] {
            data.append(contentsOf: UInt32(clamping: blob.count).bigEndianBytes)
            data.append(blob)
        }
        return data
    }

    private static func passwordAAD(_ vaultID: UUID, _ keyVersion: Int, _ kdf: KDFParams) -> AssociatedData {
        .passwordWrap(vaultID: vaultID, keyVersion: keyVersion, formatVersion: VaultHeader.currentFormatVersion, kdf: kdf)
    }

    private static func recoveryAAD(_ vaultID: UUID, _ keyVersion: Int) -> AssociatedData {
        .recoveryWrap(vaultID: vaultID, keyVersion: keyVersion, formatVersion: VaultHeader.currentFormatVersion)
    }

    private static func wrap(_ key: SymmetricKey, with wrappingKey: SymmetricKey, aad: AssociatedData) throws -> Data {
        try key.withUnsafeBytes { try AEAD.seal(Data($0), key: wrappingKey, aad: aad) }
    }

    private static func unwrap(_ wrapped: Data, with wrappingKey: SymmetricKey, aad: AssociatedData) throws -> SymmetricKey {
        var raw = try AEAD.open(wrapped, key: wrappingKey, aad: aad)
        defer { raw.resetBytes(in: 0..<raw.count) }
        guard raw.count == 32 else { throw CryptoError.malformedCiphertext }
        return SymmetricKey(data: raw)
    }
}
