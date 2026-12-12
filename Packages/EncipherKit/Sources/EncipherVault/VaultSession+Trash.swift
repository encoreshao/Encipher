import EncipherModels
import Foundation

extension VaultSession {
    public static let trashRetention: TimeInterval = 30 * 24 * 60 * 60

    /// Trashing is an ordinary encrypted edit, so it syncs and merges like one.
    @discardableResult
    public func moveToTrash(id: UUID, now: Date = Date()) throws -> VaultItem {
        var item = try item(id: id)
        item.trashedAt = now.roundedToMilliseconds
        return try save(item, now: now)
    }

    @discardableResult
    public func restore(id: UUID, now: Date = Date()) throws -> VaultItem {
        var item = try item(id: id)
        item.trashedAt = nil
        return try save(item, now: now)
    }

    /// Most recently deleted first.
    public func trashedItems(inVault vaultID: UUID) throws -> [VaultItem] {
        let session = try requireUnlocked()
        let all = vaultID == session.header.vaultID
            ? Array(session.items.values)
            : session.others[vaultID].map { Array($0.items.values) }
        guard let all else { throw VaultSessionError.noVault }
        return all
            .filter { $0.trashedAt != nil }
            .sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) }
    }

    public func emptyTrash(inVault vaultID: UUID, now: Date = Date()) throws {
        for item in try trashedItems(inVault: vaultID) {
            try delete(id: item.id, now: now)
        }
    }

    func purgeExpiredTrash(now: Date) throws {
        let session = try requireUnlocked()
        let cutoff = now.addingTimeInterval(-Self.trashRetention)
        let all = Array(session.items.values) + session.others.values.flatMap(\.items.values)
        for item in all where item.trashedAt.map({ $0 <= cutoff }) == true {
            try delete(id: item.id, now: now)
        }
    }
}
