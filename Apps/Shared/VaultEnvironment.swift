import EncipherCrypto
import EncipherStorage
import EncipherVault
import Foundation

enum VaultEnvironment {
    static func databaseURL() throws -> URL {
        do {
            return try VaultDatabase.defaultURL()
        } catch {
            #if DEBUG
            // Unsigned local builds have no App Group container; keep them usable for UI work.
            return URL.applicationSupportDirectory.appending(path: "Encipher-Debug/vault.sqlite")
            #else
            throw error
            #endif
        }
    }

    /// The keychain group shared by the app and the AutoFill extension. The team prefix is
    /// injected into Info.plist at build time; unsigned builds fall back to the default group.
    static var keychainAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty, !prefix.contains("$(")
        else { return nil }
        return prefix + "com.ekohe.encipher.shared"
    }

    static func makeSession(autoLockInterval: TimeInterval? = 300) throws -> VaultSession {
        let group = keychainAccessGroup
        return VaultSession(
            database: try VaultDatabase(url: databaseURL()),
            autoLockInterval: autoLockInterval,
            biometrics: BiometricConfiguration(
                wrapper: SecureEnclaveKeyWrapper(accessGroup: group),
                store: KeychainEnrollmentStore(accessGroup: group)
            )
        )
    }
}
