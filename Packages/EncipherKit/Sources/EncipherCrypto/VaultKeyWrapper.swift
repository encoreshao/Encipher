import CryptoKit
import Foundation

public enum BiometryKind: Equatable, Sendable {
    case none
    case touchID
    case faceID
    case opticID
}

public enum BiometricError: Error, Equatable, Sendable {
    case unavailable
    case cancelled
    /// Biometric enrollment changed or the key is gone; only the master password can unlock now.
    case keyInvalidated
    case failed(Int)
}

/// Wraps the vault key with a device-bound key that only releases it after biometric authentication.
public protocol VaultKeyWrapper: Sendable {
    func biometryKind() -> BiometryKind
    /// Replaces any existing wrapping key.
    func createKey() throws
    /// Must not require authentication, so the vault key can be re-wrapped after rotation.
    func wrap(_ key: SymmetricKey) throws -> Data
    /// Shows the biometric prompt, unless `context` has already been authenticated.
    func unwrap(_ wrapped: Data, reason: String, context: BiometricContext?) throws -> SymmetricKey
    func deleteKey() throws
}
