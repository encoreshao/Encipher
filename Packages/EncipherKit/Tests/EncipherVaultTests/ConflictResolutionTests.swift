import EncipherModels
import Foundation
import Testing
@testable import EncipherVault

@Suite struct ItemMergerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let id = UUID()

    private func login(_ password: String, at time: Date, history: [PasswordHistoryEntry] = []) -> VaultItem {
        VaultItem(id: id, title: "Bank", content: .login(Login(username: "alice", password: password)),
                  passwordHistory: history, modifiedAt: time)
    }

    @Test func newerEditWinsAndOlderPasswordGoesToHistory() {
        let merged = ItemMerger.merge(local: login("local", at: t0), remote: login("remote", at: t0.addingTimeInterval(5)))
        guard case .login(let result)? = merged?.content else { Issue.record("expected login"); return }
        #expect(result.password == "remote")
        #expect(merged?.passwordHistory == [PasswordHistoryEntry(password: "local", retiredAt: t0)])
    }

    @Test func tieKeepsLocal() {
        let merged = ItemMerger.merge(local: login("local", at: t0), remote: login("remote", at: t0))
        guard case .login(let result)? = merged?.content else { Issue.record("expected login"); return }
        #expect(result.password == "local")
    }

    @Test func editBeatsDeleteEitherWay() {
        #expect(ItemMerger.merge(local: login("kept", at: t0), remote: nil) != nil)
        #expect(ItemMerger.merge(local: nil, remote: login("kept", at: t0)) != nil)
        #expect(ItemMerger.merge(local: nil, remote: nil) == nil)
    }

    @Test func historiesAreCombinedWithoutDuplicates() {
        let shared = PasswordHistoryEntry(password: "old", retiredAt: t0.addingTimeInterval(-100))
        let merged = ItemMerger.merge(
            local: login("same", at: t0, history: [shared]),
            remote: login("same", at: t0.addingTimeInterval(1), history: [shared])
        )
        #expect(merged?.passwordHistory == [shared])
    }
}
