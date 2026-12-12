#if os(macOS)
import Foundation
import OSLog
import Security

struct BrowserPairing: Codable, Identifiable, Equatable {
    let id: String
    let browser: String
    let extensionPublicKey: Data
    let key: Data
    var lastSeq: UInt64
    let connectedAt: Date
    var lastUsedAt: Date?
}

/// One keychain item in the app's own group, so the AutoFill extension can't read browser keys.
@MainActor
enum BrowserPairings {
    static let didChange = Notification.Name("BrowserPairingsDidChange")

    private static var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.ekohe.encipher.browser-pairings",
            kSecAttrAccount as String: "pairings",
        ]
        if let prefix = VaultEnvironment.appIdentifierPrefix {
            query[kSecUseDataProtectionKeychain as String] = true
            query[kSecAttrAccessGroup as String] = prefix + "com.ekohe.encipher"
        }
        return query
    }

    private static let logger = Logger(subsystem: "com.ekohe.encipher", category: "browser")

    /// nil when the keychain can't be read; an absent item is an empty list.
    static func load() -> [BrowserPairing]? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else {
            logger.error("Reading browser pairings failed: \(status)")
            return nil
        }
        guard let pairings = try? JSONDecoder().decode([BrowserPairing].self, from: data) else {
            logger.error("Decoding browser pairings failed")
            return nil
        }
        return pairings
    }

    static func all() -> [BrowserPairing] {
        load() ?? []
    }

    static func pairing(id: String) -> BrowserPairing? {
        all().first { $0.id == id }
    }

    @discardableResult
    static func save(_ pairing: BrowserPairing) -> Bool {
        guard let current = load() else { return false }
        return write(current.filter { $0.id != pairing.id } + [pairing])
    }

    @discardableResult
    static func remove(id: String) -> Bool {
        guard let current = load() else { return false }
        return write(current.filter { $0.id != id })
    }

    private static func write(_ pairings: [BrowserPairing]) -> Bool {
        guard let data = try? JSONEncoder().encode(pairings) else { return false }
        var status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            logger.error("Writing browser pairings failed: \(status)")
            return false
        }
        NotificationCenter.default.post(name: didChange, object: nil)
        return true
    }
}
#endif
