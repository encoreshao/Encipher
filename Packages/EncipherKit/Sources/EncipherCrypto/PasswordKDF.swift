import CryptoKit
import Foundation
import Sodium

public struct KDFParams: Codable, Equatable, Sendable {
    public enum Algorithm: String, Codable, Sendable {
        case argon2id13
    }

    public static let saltLength = 16

    public let algorithm: Algorithm
    public let salt: Data
    public let opsLimit: Int
    public let memLimitBytes: Int

    public init(algorithm: Algorithm = .argon2id13, salt: Data, opsLimit: Int, memLimitBytes: Int) {
        self.algorithm = algorithm
        self.salt = salt
        self.opsLimit = opsLimit
        self.memLimitBytes = memLimitBytes
    }

    /// Fresh salt with the production cost. Must fit the iOS AutoFill extension's memory budget,
    /// because every process unlocking the vault has to use these exact parameters.
    public static func generateDefault() throws -> KDFParams {
        KDFParams(
            salt: Data(try RandomBytes.generate(count: saltLength)),
            opsLimit: 3,
            memLimitBytes: 64 * 1024 * 1024
        )
    }
}

/// Bounds a header's KDF parameters must satisfy before we spend memory on them.
/// The floor stops a tampered header from silently weakening a re-wrap; the ceiling
/// stops it from exhausting memory in the extension.
public struct KDFPolicy: Sendable {
    public let opsRange: ClosedRange<Int>
    public let memRange: ClosedRange<Int>

    public init(opsRange: ClosedRange<Int>, memRange: ClosedRange<Int>) {
        self.opsRange = opsRange
        self.memRange = memRange
    }

    public static let production = KDFPolicy(
        opsRange: 2...10,
        memRange: (32 * 1024 * 1024)...(128 * 1024 * 1024)
    )

    func validate(_ params: KDFParams) throws {
        guard params.salt.count == KDFParams.saltLength else {
            throw CryptoError.invalidKDFParams("salt must be \(KDFParams.saltLength) bytes")
        }
        guard opsRange.contains(params.opsLimit) else {
            throw CryptoError.invalidKDFParams("opsLimit \(params.opsLimit) outside \(opsRange)")
        }
        guard memRange.contains(params.memLimitBytes) else {
            throw CryptoError.invalidKDFParams("memLimit \(params.memLimitBytes) outside \(memRange)")
        }
    }
}

public enum PasswordKDF {
    public static let keyLength = 32

    public static func deriveKey(
        password: SecretBytes,
        params: KDFParams,
        policy: KDFPolicy = .production
    ) throws -> SymmetricKey {
        try policy.validate(params)
        let sodium = Sodium()
        let derived = password.withBytes { passwordBytes in
            sodium.pwHash.hash(
                outputLength: keyLength,
                passwd: passwordBytes,
                salt: Array(params.salt),
                opsLimit: params.opsLimit,
                memLimit: params.memLimitBytes,
                alg: .Argon2ID13
            )
        }
        guard var bytes = derived else { throw CryptoError.keyDerivationFailed }
        defer { sodium.utils.zero(&bytes) }
        return SymmetricKey(data: bytes)
    }
}
