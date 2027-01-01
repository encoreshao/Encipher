import Foundation
import GRDB

/// Which iCloud account the vault syncs with, so a different account never receives it unasked.
extension VaultDatabase {
    private static let accountKey = "syncAccount"
    private static let pausedAccountKey = "pausedSyncAccount"

    public func syncAccount() throws -> String? {
        try writer.read { db in try LocalStateRow.fetchOne(db, key: Self.accountKey)?.value }
    }

    /// The account that signed in while the vault belonged to another one. Sync is off while this is set.
    public func pausedSyncAccount() throws -> String? {
        try writer.read { db in try LocalStateRow.fetchOne(db, key: Self.pausedAccountKey)?.value }
    }

    /// Whether the vault may sync with this account. If not, sync is paused until `setSyncAccount`.
    public func accountSignedIn(_ account: String) throws -> Bool {
        try writer.write { db in
            let known = try LocalStateRow.fetchOne(db, key: Self.accountKey)?.value
            let mayVaultSync = try known == nil || known == account || HeaderRow.fetchCount(db) == 0
            try LocalStateRow(key: mayVaultSync ? Self.accountKey : Self.pausedAccountKey, value: account).save(db)
            return mayVaultSync
        }
    }

    /// Remembers the account for vaults that synced before accounts were recorded.
    public func accountSignedOut(_ account: String) throws {
        try writer.write { db in
            guard try !LocalStateRow.exists(db, key: Self.accountKey) else { return }
            try LocalStateRow(key: Self.accountKey, value: account).save(db)
        }
    }

    public func setSyncAccount(_ account: String) throws {
        try writer.write { db in
            try LocalStateRow(key: Self.accountKey, value: account).save(db)
            _ = try LocalStateRow.deleteOne(db, key: Self.pausedAccountKey)
        }
    }
}
