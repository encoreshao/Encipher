import EncipherCrypto
import EncipherStorage
import EncipherVault
import Foundation

enum VaultEnvironment {
    static func databaseURL() throws -> URL {
        #if DEBUG
        if isUITesting {
            _ = resetUITestVault
            return uiTestDatabaseURL
        }
        // Unsigned builds can't write to the App Group container (macOS still returns its path).
        if keychainAccessGroup == nil {
            return unsignedBuildDatabaseURL
        }
        #endif
        let url = try VaultDatabase.defaultURL()
        // A vault made by an unsigned build moves into the shared container the first time a signed
        // build runs. The original stays where it was.
        try? VaultDatabase.copyIfMissing(from: unsignedBuildDatabaseURL, to: url)
        return url
    }

    private static let unsignedBuildDatabaseURL = URL.applicationSupportDirectory.appending(path: "Encipher-Debug/vault.sqlite")

    #if DEBUG
    static let isUITesting = ProcessInfo.processInfo.arguments.contains("-resetVaultForUITests")
    private static let uiTestDatabaseURL = URL.applicationSupportDirectory.appending(path: "Encipher-UITests/vault.sqlite")

    private static let resetUITestVault: Void = {
        try? FileManager.default.removeItem(at: uiTestDatabaseURL.deletingLastPathComponent())
    }()
    #endif

    /// The keychain group shared by the app and the AutoFill extension. The team prefix is
    /// injected into Info.plist at build time; unsigned builds fall back to the default group.
    static var keychainAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty, !prefix.contains("$(")
        else { return nil }
        return prefix + "com.ekohe.encipher.shared"
    }

    static let cloudKitContainerIdentifier = "iCloud.com.ekohe.encipher"

    /// CloudKit needs a signed build with the iCloud entitlement; the team prefix resolves only when signed.
    static var isCloudSyncAvailable: Bool {
        keychainAccessGroup != nil
    }

    static func makeDatabase() throws -> VaultDatabase {
        try VaultDatabase(url: databaseURL())
    }

    static func makeSession(autoLockInterval: TimeInterval? = 300) throws -> VaultSession {
        makeSession(database: try makeDatabase(), autoLockInterval: autoLockInterval)
    }

    static func makeSession(database: VaultDatabase, autoLockInterval: TimeInterval? = 300) -> VaultSession {
        let group = keychainAccessGroup
        return VaultSession(
            database: database,
            autoLockInterval: autoLockInterval,
            biometrics: BiometricConfiguration(
                wrapper: SecureEnclaveKeyWrapper(accessGroup: group),
                store: KeychainEnrollmentStore(accessGroup: group)
            )
        )
    }
}
