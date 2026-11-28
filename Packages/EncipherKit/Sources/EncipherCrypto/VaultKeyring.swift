import CryptoKit
import Foundation

/// Synced per-vault record holding everything needed to recover the vault key on a new device.
public struct VaultHeader: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let vaultID: UUID
    public let formatVersion: Int
    public let keyVersion: Int
    public let kdf: KDFParams
    public let passwordWrappedVK: Data
    public let recoveryWrappedVK: Data
    /// HMAC of a fixed label under the vault key. Lets a holder of the key confirm it
    /// belongs to this header without needing the password or recovery key.
    public let vaultKeyCheck: Data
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
        let keyVersion = 1
        let format = VaultHeader.currentFormatVersion

        let mek = try PasswordKDF.deriveKey(password: password, params: params, policy: policy)
        let header = VaultHeader(
            vaultID: vaultID,
            formatVersion: format,
            keyVersion: keyVersion,
            kdf: params,
            passwordWrappedVK: try wrap(vaultKey, with: mek, aad: .passwordWrap(vaultID: vaultID, keyVersion: keyVersion, formatVersion: format)),
            recoveryWrappedVK: try wrap(vaultKey, with: recoveryKey.wrappingKey(vaultID: vaultID), aad: .recoveryWrap(vaultID: vaultID, keyVersion: keyVersion, formatVersion: format)),
            vaultKeyCheck: keyCheck(vaultKey, vaultID: vaultID, keyVersion: keyVersion)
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
        let vaultKey = try unwrap(header.passwordWrappedVK, with: mek, aad: passwordAAD(header))
        try verify(vaultKey, against: header)
        return vaultKey
    }

    public static func unlock(_ header: VaultHeader, recoveryKey: RecoveryKey) throws -> SymmetricKey {
        try checkFormat(header)
        let vaultKey = try unwrap(header.recoveryWrappedVK, with: recoveryKey.wrappingKey(vaultID: header.vaultID), aad: recoveryAAD(header))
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
        let mek = try PasswordKDF.deriveKey(password: newPassword, params: params, policy: policy)
        return VaultHeader(
            vaultID: header.vaultID,
            formatVersion: header.formatVersion,
            keyVersion: header.keyVersion,
            kdf: params,
            passwordWrappedVK: try wrap(vaultKey, with: mek, aad: passwordAAD(header)),
            recoveryWrappedVK: header.recoveryWrappedVK,
            vaultKeyCheck: header.vaultKeyCheck
        )
    }

    public static func regenerateRecoveryKey(
        _ header: VaultHeader,
        vaultKey: SymmetricKey
    ) throws -> (header: VaultHeader, recoveryKey: RecoveryKey) {
        try checkFormat(header)
        try verify(vaultKey, against: header)
        let recoveryKey = try RecoveryKey.generate()
        let updated = VaultHeader(
            vaultID: header.vaultID,
            formatVersion: header.formatVersion,
            keyVersion: header.keyVersion,
            kdf: header.kdf,
            passwordWrappedVK: header.passwordWrappedVK,
            recoveryWrappedVK: try wrap(vaultKey, with: recoveryKey.wrappingKey(vaultID: header.vaultID), aad: recoveryAAD(header)),
            vaultKeyCheck: header.vaultKeyCheck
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
        let keyVersion = header.keyVersion + 1
        let format = header.formatVersion
        let mek = try PasswordKDF.deriveKey(password: password, params: params, policy: policy)
        let rotated = VaultHeader(
            vaultID: header.vaultID,
            formatVersion: format,
            keyVersion: keyVersion,
            kdf: params,
            passwordWrappedVK: try wrap(vaultKey, with: mek, aad: .passwordWrap(vaultID: header.vaultID, keyVersion: keyVersion, formatVersion: format)),
            recoveryWrappedVK: try wrap(vaultKey, with: recoveryKey.wrappingKey(vaultID: header.vaultID), aad: .recoveryWrap(vaultID: header.vaultID, keyVersion: keyVersion, formatVersion: format)),
            vaultKeyCheck: keyCheck(vaultKey, vaultID: header.vaultID, keyVersion: keyVersion)
        )
        return NewVault(header: rotated, vaultKey: vaultKey, recoveryKey: recoveryKey)
    }

    /// Confirms a key obtained another way (e.g. biometric unwrap) belongs to this header.
    public static func verifyVaultKey(_ vaultKey: SymmetricKey, against header: VaultHeader) throws {
        try checkFormat(header)
        try verify(vaultKey, against: header)
    }

    private static func checkFormat(_ header: VaultHeader) throws {
        guard header.formatVersion == VaultHeader.currentFormatVersion else {
            throw CryptoError.unsupportedFormatVersion(header.formatVersion)
        }
    }

    private static func verify(_ vaultKey: SymmetricKey, against header: VaultHeader) throws {
        let label = keyCheckLabel(vaultID: header.vaultID, keyVersion: header.keyVersion)
        guard HMAC<SHA256>.isValidAuthenticationCode(header.vaultKeyCheck, authenticating: label, using: vaultKey) else {
            throw CryptoError.authenticationFailed
        }
    }

    private static func keyCheck(_ vaultKey: SymmetricKey, vaultID: UUID, keyVersion: Int) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: keyCheckLabel(vaultID: vaultID, keyVersion: keyVersion), using: vaultKey))
    }

    private static func keyCheckLabel(vaultID: UUID, keyVersion: Int) -> Data {
        Data("encipher.vk-check".utf8) + Data(vaultID.bytes) + Data(UInt32(keyVersion).bigEndianBytes)
    }

    private static func passwordAAD(_ header: VaultHeader) -> AssociatedData {
        .passwordWrap(vaultID: header.vaultID, keyVersion: header.keyVersion, formatVersion: header.formatVersion)
    }

    private static func recoveryAAD(_ header: VaultHeader) -> AssociatedData {
        .recoveryWrap(vaultID: header.vaultID, keyVersion: header.keyVersion, formatVersion: header.formatVersion)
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
