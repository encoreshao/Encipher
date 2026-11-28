import EncipherModels
import Foundation

/// Merges two versions of an item edited on different devices. Nothing is lost: the newer
/// edit wins, the other version's password goes into history, and an edit beats a delete.
enum ItemMerger {
    /// nil means deleted.
    static func merge(local: VaultItem?, remote: VaultItem?) -> VaultItem? {
        switch (local, remote) {
        case (nil, nil):
            return nil
        case (let item?, nil), (nil, let item?):
            return item
        case (let local?, let remote?):
            var (winner, loser) = local.modifiedAt >= remote.modifiedAt ? (local, remote) : (remote, local)
            var history = winner.passwordHistory + loser.passwordHistory
            if case .login(let kept) = winner.content, case .login(let replaced) = loser.content,
               kept.password != replaced.password, !replaced.password.isEmpty {
                history.append(PasswordHistoryEntry(password: replaced.password, retiredAt: loser.modifiedAt))
            }
            var seen = Set<String>()
            winner.passwordHistory = Array(
                history
                    .sorted { $0.retiredAt < $1.retiredAt }
                    .filter { seen.insert("\($0.retiredAt.timeIntervalSince1970)|\($0.password)").inserted }
                    .suffix(VaultSession.passwordHistoryLimit)
            )
            return winner
        }
    }
}

extension OpenedRecord {
    var item: VaultItem? {
        if case .item(let item) = self { item } else { nil }
    }
}
