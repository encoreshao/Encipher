import EncipherCrypto
import Foundation
import Security

public enum PasswordRequiredReason: Equatable, Sendable {
    case restarted
    case expired
    case vaultKeyChanged
}

public enum BiometricStatus: Equatable, Sendable {
    /// No biometric hardware/enrollment on this device, or not configured for this session.
    case unavailable
    /// Available but the user hasn't turned it on.
    case disabled
    case available(BiometryKind)
    /// Turned on, but the master password must be entered first.
    case passwordRequired(PasswordRequiredReason)
}

/// Device-local record; never synced.
public struct BiometricEnrollment: Codable, Equatable, Sendable {
    public var vaultID: UUID
    public var keyVersion: Int
    public var wrappedVaultKey: Data
    public var lastPasswordUnlockAt: Date
    public var bootTime: Date?

    public init(vaultID: UUID, keyVersion: Int, wrappedVaultKey: Data, lastPasswordUnlockAt: Date, bootTime: Date?) {
        self.vaultID = vaultID
        self.keyVersion = keyVersion
        self.wrappedVaultKey = wrappedVaultKey
        self.lastPasswordUnlockAt = lastPasswordUnlockAt
        self.bootTime = bootTime
    }
}

public protocol BiometricEnrollmentStore: Sendable {
    func load() throws -> BiometricEnrollment?
    func save(_ enrollment: BiometricEnrollment) throws
    func delete() throws
}

public struct BiometricConfiguration: Sendable {
    public static let defaultPasswordReentryInterval: TimeInterval = 14 * 24 * 60 * 60

    public var wrapper: any VaultKeyWrapper
    public var store: any BiometricEnrollmentStore
    public var passwordReentryInterval: TimeInterval
    public var bootTime: @Sendable () -> Date?

    public init(
        wrapper: any VaultKeyWrapper,
        store: any BiometricEnrollmentStore,
        passwordReentryInterval: TimeInterval = defaultPasswordReentryInterval,
        bootTime: @escaping @Sendable () -> Date? = SystemBootTime.current
    ) {
        self.wrapper = wrapper
        self.store = store
        self.passwordReentryInterval = passwordReentryInterval
        self.bootTime = bootTime
    }
}

public enum SystemBootTime {
    @Sendable
    public static func current() -> Date? {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &bootTime, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(bootTime.tv_sec) + Double(bootTime.tv_usec) / 1_000_000)
    }
}

/// Stores the enrollment in the shared keychain group so the AutoFill extension can use it.
public struct KeychainEnrollmentStore: BiometricEnrollmentStore {
    private let service: String
    private let accessGroup: String?

    public init(service: String = "com.ekohe.encipher.biometric-enrollment", accessGroup: String?) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func load() throws -> BiometricEnrollment? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw BiometricError.failed(Int(status)) }
        return try JSONDecoder().decode(BiometricEnrollment.self, from: data)
    }

    public func save(_ enrollment: BiometricEnrollment) throws {
        try delete()
        var attributes = baseQuery()
        attributes[kSecValueData as String] = try JSONEncoder().encode(enrollment)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw BiometricError.failed(Int(status)) }
    }

    public func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BiometricError.failed(Int(status)) }
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}
