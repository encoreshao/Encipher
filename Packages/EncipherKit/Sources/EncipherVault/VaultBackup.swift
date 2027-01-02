import CryptoKit
import EncipherCrypto
import EncipherModels
import Foundation

public enum VaultBackupError: Error, Equatable, Sendable {
    case tooLarge
    case notABackup
    case unsupportedVersion(Int)
}

/// Password-encrypted export of every vault item. The format is documented in
/// docs/BACKUP_FORMAT.md so a backup can be decrypted without Encipher.
public enum VaultBackup {
    public static let formatIdentifier = "encipher-backup"
    /// Version 1 holds one vault's items; version 2 holds every vault with its own.
    public static let currentVersion = 2
    public static let fileExtension = "encipherbackup"
    /// Far beyond any real vault; stops a hostile file from exhausting memory.
    public static let maximumFileSize = 50 * 1024 * 1024

    struct Envelope: Codable {
        let format: String
        let version: Int
        let createdAt: Int64
        let kdf: KDFParams
        let ciphertext: Data
    }

    public struct Vault: Codable, Equatable, Sendable {
        /// Never carries the vault's key.
        public let profile: VaultProfile
        public let isMain: Bool
        public let items: [VaultItem]

        public init(profile: VaultProfile, isMain: Bool, items: [VaultItem]) {
            var profile = profile
            profile.key = nil
            self.profile = profile
            self.isMain = isMain
            self.items = items
        }
    }

    public enum Contents: Equatable, Sendable {
        case items([VaultItem])
        case vaults([Vault])

        var version: Int {
            switch self {
            case .items: 1
            case .vaults: 2
            }
        }
    }

    private struct ItemsPayload: Codable {
        let items: [VaultItem]
    }

    private struct VaultsPayload: Codable {
        let vaults: [Vault]
    }

    public static func export(
        _ contents: Contents,
        password: String,
        kdfParams: KDFParams? = nil,
        policy: KDFPolicy = .production,
        now: Date = Date()
    ) throws -> Data {
        let params = try kdfParams ?? KDFParams.generateDefault()
        let key = try PasswordKDF.deriveKey(password: SecretBytes(password: password), params: params, policy: policy)
        let createdAt = Int64((now.timeIntervalSince1970 * 1000).rounded())
        var plaintext = switch contents {
        case .items(let items): try ItemCodec.jsonEncoder().encode(ItemsPayload(items: items))
        case .vaults(let vaults): try ItemCodec.jsonEncoder().encode(VaultsPayload(vaults: vaults))
        }
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }

        let ciphertext = try AEAD.seal(
            plaintext,
            key: key,
            aad: .backup(version: contents.version, kdf: params, createdAtMilliseconds: createdAt)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Envelope(
            format: formatIdentifier,
            version: contents.version,
            createdAt: createdAt,
            kdf: params,
            ciphertext: ciphertext
        ))
    }

    /// Throws `CryptoError.authenticationFailed` for a wrong password or a tampered file.
    public static func decrypt(_ data: Data, password: String, policy: KDFPolicy = .production) throws -> Contents {
        guard data.count <= maximumFileSize else { throw VaultBackupError.tooLarge }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.format == formatIdentifier
        else { throw VaultBackupError.notABackup }
        guard (1...currentVersion).contains(envelope.version) else { throw VaultBackupError.unsupportedVersion(envelope.version) }

        let key = try PasswordKDF.deriveKey(password: SecretBytes(password: password), params: envelope.kdf, policy: policy)
        var plaintext = try AEAD.open(
            envelope.ciphertext,
            key: key,
            aad: .backup(version: envelope.version, kdf: envelope.kdf, createdAtMilliseconds: envelope.createdAt)
        )
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        return envelope.version == 1
            ? .items(try ItemCodec.jsonDecoder().decode(ItemsPayload.self, from: plaintext).items)
            : .vaults(try ItemCodec.jsonDecoder().decode(VaultsPayload.self, from: plaintext).vaults)
    }
}
