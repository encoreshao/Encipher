#if os(macOS)
import Foundation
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

    static func all() -> [BrowserPairing] {
        var query = baseQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return [] }
        return (try? JSONDecoder().decode([BrowserPairing].self, from: data)) ?? []
    }

    static func pairing(id: String) -> BrowserPairing? {
        all().first { $0.id == id }
    }

    static func save(_ pairing: BrowserPairing) {
        write(all().filter { $0.id != pairing.id } + [pairing])
    }

    static func remove(id: String) {
        write(all().filter { $0.id != id })
    }

    private static func write(_ pairings: [BrowserPairing]) {
        guard let data = try? JSONEncoder().encode(pairings) else { return }
        if SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(item as CFDictionary, nil)
        }
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
#endif
