import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

@Suite struct ExportTests {
    @Test func exportNeedsTheMasterPasswordAndLeavesRecentlyDeletedOut() async throws {
        let policy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
        let session = VaultSession(database: try VaultDatabase.inMemory(), autoLockInterval: nil, kdfPolicy: policy) {
            KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
        }
        _ = try await session.createVault(password: "correct horse battery")
        try await session.save(VaultItem(title: "Bank", content: .secureNote))
        let shop = try await session.save(VaultItem(title: "Shop", content: .secureNote))
        try await session.moveToTrash(id: shop.id)

        await #expect(throws: (any Error).self) { try await session.itemsForExport(masterPassword: "not the password") }
        #expect(try await session.itemsForExport(masterPassword: "correct horse battery").map(\.title) == ["Bank"])
    }
}
