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

    static func makeSession(autoLockInterval: TimeInterval? = 300) throws -> VaultSession {
        VaultSession(database: try VaultDatabase(url: databaseURL()), autoLockInterval: autoLockInterval)
    }
}
