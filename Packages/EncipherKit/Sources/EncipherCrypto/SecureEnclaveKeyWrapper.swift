import CryptoKit
import CryptoTokenKit
import Foundation
import LocalAuthentication
import OSLog
import Security

private let logger = Logger(subsystem: "com.ekohe.encipher", category: "biometrics")

/// P-256 key generated inside the Secure Enclave (never exportable). The vault key is
/// ECIES-encrypted to its public half; decrypting needs Face ID / Touch ID, and stops working
/// for good if the enrolled biometrics change (`.biometryCurrentSet`).
public struct SecureEnclaveKeyWrapper: VaultKeyWrapper {
    private static let algorithm: SecKeyAlgorithm = .eciesEncryptionCofactorVariableIVX963SHA256AESGCM

    private let tag: Data
    private let accessGroup: String?

    /// `accessGroup` must be the keychain group shared with the AutoFill extension.
    public init(tag: String = "com.ekohe.encipher.biometric-wrap", accessGroup: String?) {
        self.tag = Data(tag.utf8)
        self.accessGroup = accessGroup
    }

    public func biometryKind() -> BiometryKind {
        let context = LAContext()
        var error: NSError?
        // A lockout is temporary: the hardware and enrolled fingers are still there.
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
                || error?.code == LAError.Code.biometryLockout.rawValue
        else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        case .none: return .none
        @unknown default: return .none
        }
    }

    public func createKey() throws {
        try deleteKey()
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet],
            &error
        ) else { throw Self.map(error) }

        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecUseDataProtectionKeychain as String: true,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tag,
                kSecAttrAccessControl as String: access,
            ] as [String: Any],
        ]
        if let accessGroup {
            attributes[kSecAttrAccessGroup as String] = accessGroup
        }
        guard SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil else { throw Self.map(error) }
    }

    public func wrap(_ key: SymmetricKey) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(try privateKey(context: nil)) else {
            throw BiometricError.keyInvalidated
        }
        var error: Unmanaged<CFError>?
        let plaintext = key.withUnsafeBytes { Data($0) } as CFData
        guard let wrapped = SecKeyCreateEncryptedData(publicKey, Self.algorithm, plaintext, &error) else {
            throw Self.map(error)
        }
        return wrapped as Data
    }

    public func unwrap(_ wrapped: Data, reason: String, context: BiometricContext?) throws -> SymmetricKey {
        let laContext = context?.laContext ?? LAContext()
        laContext.localizedReason = reason
        let privateKey = try privateKey(context: laContext)
        var error: Unmanaged<CFError>?
        guard let decrypted = SecKeyCreateDecryptedData(privateKey, Self.algorithm, wrapped as CFData, &error) else {
            throw Self.map(error)
        }
        var raw = decrypted as Data
        defer { raw.resetBytes(in: 0..<raw.count) }
        guard raw.count == 32 else { throw BiometricError.keyInvalidated }
        return SymmetricKey(data: raw)
    }

    public func deleteKey() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BiometricError.failed(Int(status))
        }
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    private func privateKey(context: LAContext?) throws -> SecKey {
        var query = baseQuery()
        query[kSecReturnRef as String] = true
        if let context {
            query[kSecUseAuthenticationContext as String] = context
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw status == errSecItemNotFound ? BiometricError.keyInvalidated : BiometricError.failed(Int(status))
        }
        return item as! SecKey
    }

    private static func map(_ error: Unmanaged<CFError>?) -> BiometricError {
        guard let error = error?.takeRetainedValue() else { return .failed(-1) }
        return map(error as Error as NSError)
    }

    static func map(_ nsError: NSError) -> BiometricError {
        logger.error("Secure Enclave operation failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
        if nsError.domain == TKError.errorDomain {
            switch TKError.Code(rawValue: nsError.code) {
            case .canceledByUser?:
                return .cancelled
            // The wrapped vault key doesn't belong to this Secure Enclave key, so it can never be unwrapped.
            case .corruptedData?, .objectNotFound?:
                return .keyInvalidated
            default:
                return .failed(nsError.code)
            }
        }
        if nsError.domain == LAError.errorDomain {
            switch LAError.Code(rawValue: nsError.code) {
            case .userCancel?, .systemCancel?, .appCancel?, .userFallback?:
                return .cancelled
            case .biometryNotAvailable?, .biometryNotEnrolled?, .biometryLockout?, .passcodeNotSet?:
                return .unavailable
            default:
                return .failed(nsError.code)
            }
        }
        switch OSStatus(truncatingIfNeeded: nsError.code) {
        case errSecUserCanceled:
            return .cancelled
        case errSecItemNotFound, errSecAuthFailed:
            return .keyInvalidated
        default:
            return .failed(nsError.code)
        }
    }
}
