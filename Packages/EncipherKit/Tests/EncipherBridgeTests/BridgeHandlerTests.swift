import EncipherAutoFillCore
import EncipherModels
import Foundation
import Testing
@testable import EncipherBridge

@MainActor
final class FakeVault: BridgeVault {
    var isUnlocked = true
    let appVersion = "1.0"
    var logins: [BridgeVaultItem] = []
    var confirmAnswer = false
    var locksDuringConfirm = false
    private(set) var confirmCount = 0
    private(set) var unlockRequests = 0
    private(set) var used: [UUID] = []
    private(set) var copied: [String] = []

    func requestUnlock() { unlockRequests += 1 }
    func lock() { isUnlocked = false }
    func allLogins() async -> [BridgeVaultItem] { logins }
    func search(_ query: String) async -> [BridgeVaultItem] { logins.filter { $0.item.title.localizedCaseInsensitiveContains(query) } }
    func confirmFill(title: String, savedFor: String, on origin: String) async -> Bool {
        confirmCount += 1
        if locksDuringConfirm { isUnlocked = false }
        return confirmAnswer
    }
    func markUsed(_ id: UUID) { used.append(id) }
    func copySecret(_ value: String, itemID: UUID) { copied.append(value) }
}

private let rfcSecret = TOTPConfig(secret: Data("12345678901234567890".utf8))

private func login(_ title: String, url: String, mode: URLMatchMode? = nil, totp: TOTPConfig? = nil) -> BridgeVaultItem {
    BridgeVaultItem(
        item: VaultItem(title: title, content: .login(Login(username: "jane", password: "pw-\(title)", urls: [LoginURL(url, matchMode: mode)], totp: totp))),
        vaultID: UUID(), vaultName: "Personal", vaultColorIndex: 0
    )
}

@MainActor
@Suite struct BridgeHandlerTests {
    let vault = FakeVault()
    let handler: BridgeHandler

    init() {
        handler = BridgeHandler(vault: vault, matcher: DomainMatcher(suffixList: PublicSuffixList.bundled!),
                                now: { Date(timeIntervalSince1970: 59) })
    }

    @Test func statusReportsLockState() async {
        vault.isUnlocked = false
        let response = await handler.handle(BridgeRequest(id: 1, type: "status"))
        #expect(response.ok && response.state == "locked" && response.appVersion == "1.0")
    }

    @Test func lockRequestLocksTheVault() async {
        let response = await handler.handle(BridgeRequest(id: 1, type: "lock"))
        #expect(response.ok && !vault.isUnlocked)
    }

    @Test func lockedVaultRefusesEverythingButStatus() async {
        vault.isUnlocked = false
        vault.logins = [login("GitHub", url: "https://github.com")]
        for type in ["suggestions", "search", "reveal", "totp", "copy"] {
            let response = await handler.handle(BridgeRequest(id: 1, type: type, origin: "https://github.com", query: "Git",
                                                              itemID: vault.logins[0].item.id, fields: [.password], field: .password))
            #expect(response == .failure(1, .locked))
        }
        #expect(vault.copied.isEmpty)
    }

    @Test func unlockAsksTheApp() async {
        vault.isUnlocked = false
        _ = await handler.handle(BridgeRequest(id: 1, type: "unlock"))
        #expect(vault.unlockRequests == 1)
    }

    @Test func suggestionsOnlyIncludeMatchingLoginsInVaultOrder() async {
        vault.logins = [login("Work GitHub", url: "https://github.com"), login("Bank", url: "https://bank.example"),
                        login("GitHub", url: "github.com"), login("Never", url: "https://github.com", mode: .never)]
        let response = await handler.handle(BridgeRequest(id: 2, type: "suggestions", origin: "https://github.com/login"))
        #expect(response.items?.map(\.title) == ["Work GitHub", "GitHub"])
        #expect(response.items?.first?.username == "jane")
    }

    @Test func searchReturnsItemsWithoutSecrets() async throws {
        vault.logins = [login("GitHub", url: "https://github.com", totp: rfcSecret)]
        let response = await handler.handle(BridgeRequest(id: 3, type: "search", query: "git"))
        let item = try #require(response.items?.first)
        #expect(item.hasTOTP && item.url == "https://github.com")
        #expect(!String(decoding: try JSONEncoder().encode(response), as: UTF8.self).contains("pw-GitHub"))
    }

    @Test func revealOnAMatchingSiteNeedsNoConfirmation() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        let response = await handler.handle(BridgeRequest(id: 4, type: "reveal", origin: "https://github.com/login",
                                                          itemID: github.item.id, fields: [.username, .password]))
        #expect(response.values == ["username": "jane", "password": "pw-GitHub"])
        #expect(vault.confirmCount == 0 && vault.used == [github.item.id])
    }

    @Test func revealOnAnotherSiteIsDeclinedUnlessTheUserAgrees() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        let request = BridgeRequest(id: 5, type: "reveal", origin: "https://g1thub.com", itemID: github.item.id, fields: [.password])
        #expect(await handler.handle(request) == .failure(5, .declined))
        vault.confirmAnswer = true
        #expect(await handler.handle(request).values == ["password": "pw-GitHub"])
        #expect(vault.confirmCount == 2)
    }

    @Test func revealIsRefusedWhenTheVaultLocksDuringConfirmation() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        vault.confirmAnswer = true
        vault.locksDuringConfirm = true
        let request = BridgeRequest(id: 5, type: "reveal", origin: "https://g1thub.com", itemID: github.item.id, fields: [.password])
        #expect(await handler.handle(request) == .failure(5, .locked))
        #expect(vault.used.isEmpty)
    }

    @Test func totpReturnsTheCurrentCode() async {
        let github = login("GitHub", url: "https://github.com", totp: rfcSecret)
        vault.logins = [github]
        let response = await handler.handle(BridgeRequest(id: 6, type: "totp", itemID: github.item.id))
        #expect(response.values == ["totp": "287082"] && response.secondsRemaining == 1)
    }

    @Test func copyGoesThroughTheApp() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        _ = await handler.handle(BridgeRequest(id: 7, type: "copy", itemID: github.item.id, field: .password))
        #expect(vault.copied == ["pw-GitHub"])
    }

    @Test func unknownItemsAndRequests() async {
        #expect(await handler.handle(BridgeRequest(id: 8, type: "reveal", origin: "https://a.com", itemID: UUID(), fields: [.password])) == .failure(8, .notFound))
        #expect(await handler.handle(BridgeRequest(id: 9, type: "teleport")) == .failure(9, .unsupported))
        #expect(await handler.handle(BridgeRequest(id: 10, type: "suggestions")) == .failure(10, .badRequest))
    }
}
