import CryptoKit
import EncipherModels
import Foundation
import Security

public enum PasskeyError: Error, Equatable, Sendable {
    case unsupportedAlgorithm
    case invalidPrivateKey
    case randomGenerationFailed
}

/// The WebAuthn authenticator side of passkeys: ES256 (P-256) keys, "none" attestation.
/// Passkeys sync through iCloud, so they are flagged backup-eligible and backed up, and the
/// signature counter stays 0 (as Apple's synced passkeys do).
public enum PasskeyAuthenticator {
    public static let es256 = -7

    /// All zeros: "none" attestation makes no claim about the authenticator model.
    static let aaguid = Data(count: 16)
    static let credentialIDLength = 16

    struct Flags: OptionSet {
        let rawValue: UInt8
        static let userPresent = Flags(rawValue: 0x01)
        static let userVerified = Flags(rawValue: 0x04)
        static let backupEligible = Flags(rawValue: 0x08)
        static let backedUp = Flags(rawValue: 0x10)
        static let attestedCredentialData = Flags(rawValue: 0x40)

        /// The vault was unlocked (password or biometrics) before any passkey use.
        static let base: Flags = [.userPresent, .userVerified, .backupEligible, .backedUp]
    }

    public struct Registration: Sendable {
        public let passkey: PasskeyRecord
        public let attestationObject: Data
    }

    public struct Assertion: Equatable, Sendable {
        public let authenticatorData: Data
        public let signature: Data
        public let credentialID: Data
        public let userHandle: Data
    }

    /// `supportedAlgorithms` comes from the relying party; empty means "any".
    public static func register(
        relyingPartyID: String,
        userName: String,
        userHandle: Data,
        supportedAlgorithms: [Int]
    ) throws -> Registration {
        guard supportedAlgorithms.isEmpty || supportedAlgorithms.contains(es256) else {
            throw PasskeyError.unsupportedAlgorithm
        }
        let key = P256.Signing.PrivateKey()
        let credentialID = try randomBytes(credentialIDLength)

        var attestedCredentialData = aaguid
        attestedCredentialData.append(contentsOf: [UInt8(credentialID.count >> 8), UInt8(credentialID.count & 0xFF)])
        attestedCredentialData.append(credentialID)
        attestedCredentialData.append(coseKey(key.publicKey))

        let authenticatorData = authenticatorData(
            relyingPartyID: relyingPartyID,
            flags: Flags.base.union(.attestedCredentialData),
            attestedCredentialData: attestedCredentialData
        )
        let attestationObject = CBOR.map([
            (.text("fmt"), .text("none")),
            (.text("attStmt"), .map([])),
            (.text("authData"), .bytes(authenticatorData)),
        ]).encoded

        return Registration(
            passkey: PasskeyRecord(
                relyingPartyID: relyingPartyID,
                credentialID: credentialID,
                userHandle: userHandle,
                username: userName,
                privateKey: key.rawRepresentation
            ),
            attestationObject: attestationObject
        )
    }

    public static func assert(_ passkey: PasskeyRecord, clientDataHash: Data) throws -> Assertion {
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: passkey.privateKey) else {
            throw PasskeyError.invalidPrivateKey
        }
        let authenticatorData = authenticatorData(relyingPartyID: passkey.relyingPartyID, flags: .base, attestedCredentialData: nil)
        let signature = try key.signature(for: authenticatorData + clientDataHash)
        return Assertion(
            authenticatorData: authenticatorData,
            signature: signature.derRepresentation,
            credentialID: passkey.credentialID,
            userHandle: passkey.userHandle
        )
    }

    /// rpIdHash (32) | flags (1) | signCount (4, always 0) | attested credential data (registration only).
    static func authenticatorData(relyingPartyID: String, flags: Flags, attestedCredentialData: Data?) -> Data {
        var data = Data(SHA256.hash(data: Data(relyingPartyID.utf8)))
        data.append(flags.rawValue)
        data.append(contentsOf: [0, 0, 0, 0])
        if let attestedCredentialData {
            data.append(attestedCredentialData)
        }
        return data
    }

    /// COSE_Key for an EC2 P-256 ES256 public key, keys in CTAP2 canonical order.
    static func coseKey(_ publicKey: P256.Signing.PublicKey) -> Data {
        let raw = publicKey.rawRepresentation
        return CBOR.map([
            (.int(1), .int(2)),
            (.int(3), .int(es256)),
            (.int(-1), .int(1)),
            (.int(-2), .bytes(Data(raw.prefix(32)))),
            (.int(-3), .bytes(Data(raw.suffix(32)))),
        ]).encoded
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw PasskeyError.randomGenerationFailed
        }
        return Data(bytes)
    }
}

/// Just enough CBOR (RFC 8949) for WebAuthn attestation objects and COSE keys.
/// Map entries are written in the order given, so callers supply canonical order.
indirect enum CBOR {
    case int(Int)
    case bytes(Data)
    case text(String)
    case map([(CBOR, CBOR)])

    var encoded: Data {
        switch self {
        case .int(let value):
            value >= 0 ? Self.head(major: 0, UInt64(value)) : Self.head(major: 1, UInt64(-1 - value))
        case .bytes(let data):
            Self.head(major: 2, UInt64(data.count)) + data
        case .text(let string):
            Self.head(major: 3, UInt64(string.utf8.count)) + Data(string.utf8)
        case .map(let pairs):
            pairs.reduce(Self.head(major: 5, UInt64(pairs.count))) { $0 + $1.0.encoded + $1.1.encoded }
        }
    }

    private static func head(major: UInt8, _ value: UInt64) -> Data {
        let type = major << 5
        switch value {
        case 0..<24:
            return Data([type | UInt8(value)])
        case 24..<0x100:
            return Data([type | 24, UInt8(value)])
        case 0x100..<0x10000:
            return Data([type | 25, UInt8(value >> 8), UInt8(value & 0xFF)])
        default:
            return Data([type | 26]) + withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
        }
    }
}
