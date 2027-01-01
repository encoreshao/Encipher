import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct PasswordStrengthTests {
    @Test(arguments: [
        "aaaaaaaaaa", "1234567890", "password12", "Password123!", "P@ssw0rd2024", "qwertyuiop", "abcabcabcabc",
        "iloveyou2020", "letmein!!!", "zxcvbnm123", "9876543210", "dragondragon", "19841984",
    ])
    func guessablePasswordsAreRefusedAsMasterPasswords(_ password: String) {
        #expect(PasswordStrength.bits(of: password) < PasswordStrength.minimumMasterBits, "\(PasswordStrength.bits(of: password)) bits")
    }

    @Test(arguments: ["correct horse battery", "another long one", "我的猫喜欢在星期天睡觉"])
    func memorablePhrasesAreAllowedAsMasterPasswords(_ password: String) {
        #expect(PasswordStrength.bits(of: password) >= PasswordStrength.minimumMasterBits, "\(PasswordStrength.bits(of: password)) bits")
    }

    @Test func generatedPasswordsAreNeverWeak() throws {
        for _ in 0..<200 {
            #expect(PasswordStrength.bits(of: try PasswordGenerator.characters(CharacterOptions(length: 14)).value) >= PasswordStrength.weakBits)
            #expect(PasswordStrength.bits(of: try PasswordGenerator.passphrase(PassphraseOptions()).value) >= PasswordStrength.weakBits)
        }
    }

    @Test func emptyAndVeryLongInputs() {
        #expect(PasswordStrength.bits(of: "") == 0)
        #expect(PasswordStrength.bits(of: String(repeating: "a", count: 100_000)) < PasswordStrength.minimumMasterBits)
    }
}

@Suite struct PasswordHealthTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let strong = "vK9#qLz2!mRt8@Wx"

    private func login(_ password: String, age days: Double = 1) -> VaultItem {
        VaultItem(
            title: "Login", content: .login(Login(username: "a", password: password)),
            createdAt: now.addingTimeInterval(-days * 86_400)
        )
    }

    private func findings(_ items: [VaultItem]) -> [Set<PasswordHealth.Finding>] {
        let health = PasswordHealth(items: items, now: now)
        return items.map { health.findings[$0.id] ?? [] }
    }

    @Test func eachFinding() {
        #expect(findings([login(strong)]) == [[]])
        #expect(findings([login("hunter2")]) == [[.weak]])
        #expect(findings([login(strong), login(strong)]) == [[.reused], [.reused]])
        #expect(findings([login(strong, age: 400)]) == [[.old]])
        #expect(findings([login("")]) == [[]])
    }

    @Test func aChangedPasswordIsNotOld() {
        var item = login(strong, age: 400)
        item.passwordHistory = [PasswordHistoryEntry(password: "before", retiredAt: now.addingTimeInterval(-86_400))]
        #expect(findings([item]) == [[]])
    }

    @Test func deletedItemsAndIgnoredWarningsAreLeftOut() {
        var deleted = login(strong)
        deleted.trashedAt = now
        var ignored = login("hunter2")
        ignored.ignoredWarnings = ["weak", "from-a-newer-version"]
        #expect(findings([login(strong), deleted, ignored]) == [[], [], []])
    }
}
