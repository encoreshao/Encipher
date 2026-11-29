import CryptoKit
import EncipherCrypto
import Foundation

extension VaultSession {
    /// Encrypts device-only data (website icons) so the files reveal nothing while the vault is
    /// locked. The key is derived from the vault key, so a key rotation makes old blobs unreadable.
    public func sealLocalCache(_ data: Data, name: String) throws -> Data {
        let session = try requireUnlocked()
        return try AEAD.seal(data, key: Self.localCacheKey(session.vaultKey), aad: .localCache(
            vaultID: session.header.vaultID, keyVersion: session.header.keyVersion, name: name
        ))
    }

    public func openLocalCache(_ data: Data, name: String) throws -> Data {
        let session = try requireUnlocked()
        return try AEAD.open(data, key: Self.localCacheKey(session.vaultKey), aad: .localCache(
            vaultID: session.header.vaultID, keyVersion: session.header.keyVersion, name: name
        ))
    }

    private static func localCacheKey(_ vaultKey: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: vaultKey, info: Data("encipher.local-cache.v1".utf8), outputByteCount: 32)
    }
}
