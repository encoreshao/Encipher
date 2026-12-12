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

    let currentVaultID = UUID()
    let otherVaultID = UUID()
    var neverSave: Set<String> = []
    private(set) var saved: [(login: Login, title: String, vaultID: UUID?)] = []
    private(set) var updated: [(UUID, String)] = []
    private(set) var generated: [String] = []

    func vaultSummaries() -> [BridgeVaultSummary] {
        [BridgeVaultSummary(vaultID: currentVaultID, name: "Personal", colorIndex: 0, isCurrent: true),
         BridgeVaultSummary(vaultID: otherVaultID, name: "Work", colorIndex: 1, isCurrent: false)]
    }
    func saveLogin(_ login: Login, title: String, inVault: UUID?) async throws -> UUID {
        saved.append((login, title, inVault))
        return UUID()
    }
    func updatePassword(itemID: UUID, password: String) async throws { updated.append((itemID, password)) }
    func generatePassword() async throws -> String {
        generated.append("generated-1")
        return "generated-1"
    }
    func isNeverSave(_ domain: String) async -> Bool { neverSave.contains(domain) }
    var neverSaveFails = false
    func addNeverSave(_ domain: String) async throws {
        if neverSaveFails { throw CancellationError() }
        neverSave.insert(domain)
    }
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
        for type in ["suggestions", "search", "reveal", "totp", "copy", "vaults", "saveCheck", "save", "update", "generate", "neverSave"] {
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

    private func saveCheck(_ username: String, _ password: String, origin: String = "https://github.com/login") async -> BridgeResponse {
        await handler.handle(BridgeRequest(id: 20, type: "saveCheck", origin: origin, username: username, password: password))
    }

    @Test func vaultsListsSummaries() async {
        let response = await handler.handle(BridgeRequest(id: 1, type: "vaults"))
        #expect(response.vaults?.map(\.name) == ["Personal", "Work"] && response.vaults?.first?.isCurrent == true)
    }

    @Test func saveCheckIsNoneForNeverSaveSameOrEmptyPassword() async {
        vault.logins = [login("GitHub", url: "https://github.com")]
        vault.neverSave = ["bank.example"]
        #expect(await saveCheck("new", "x", origin: "https://login.bank.example").action == "none")
        #expect(await saveCheck(" JANE ", "pw-GitHub").action == "none")
        #expect(await saveCheck("new", "").action == "none")
    }

    @Test func saveCheckUpdatesADifferentPasswordForTheSameUsername() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        let response = await saveCheck("jane", "changed")
        #expect(response.action == "update" && response.itemID == github.item.id)
    }

    @Test func saveCheckSavesOtherwise() async {
        vault.logins = [login("GitHub", url: "https://github.com"), login("Bank", url: "https://bank.example")]
        let response = await saveCheck("john", "secret")
        #expect(response.action == "save" && response.itemID == nil)
        #expect(await saveCheck("jane", "secret", origin: "https://other.example").action == "save")
    }

    @Test func saveCreatesALoginForTheOriginInTheRequestedVault() async {
        let response = await handler.handle(BridgeRequest(id: 1, type: "save", origin: "https://www.github.com/login", username: "jane", password: "pw", vaultID: vault.otherVaultID))
        #expect(response.ok && response.itemID != nil)
        let saved = vault.saved.first
        #expect(saved?.title == "github.com" && saved?.vaultID == vault.otherVaultID)
        #expect(saved?.login.username == "jane" && saved?.login.password == "pw" && saved?.login.urls.map(\.value) == ["https://www.github.com/login"])
    }

    @Test func saveRejectsUnknownVaultsAndEmptyPasswords() async {
        let unknown = await handler.handle(BridgeRequest(id: 1, type: "save", origin: "https://github.com", username: "a", password: "pw", vaultID: UUID()))
        let empty = await handler.handle(BridgeRequest(id: 2, type: "save", origin: "https://github.com", username: "a", password: ""))
        #expect(unknown == .failure(1, .notFound) && empty == .failure(2, .badRequest))
        #expect(vault.saved.isEmpty)
    }

    @Test func updateChangesAnItemSavedForTheOrigin() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        let response = await handler.handle(BridgeRequest(id: 1, type: "update", origin: "https://github.com", itemID: github.item.id, password: "new"))
        #expect(response.ok && vault.updated.first?.0 == github.item.id && vault.updated.first?.1 == "new" && vault.used == [github.item.id])
    }

    @Test func updateRefusesAnItemNotSavedForTheOrigin() async {
        let github = login("GitHub", url: "https://github.com")
        vault.logins = [github]
        let response = await handler.handle(BridgeRequest(id: 1, type: "update", origin: "https://evil.example", itemID: github.item.id, password: "new"))
        #expect(response == .failure(1, .notFound) && vault.updated.isEmpty)
    }

    @Test func generateRecordsHistoryAndReturnsThePassword() async {
        let response = await handler.handle(BridgeRequest(id: 1, type: "generate", origin: "https://github.com"))
        #expect(response.password == "generated-1" && vault.generated == ["generated-1"])
    }

    @Test func neverSaveCoversTheWholeRegistrableDomain() async {
        _ = await handler.handle(BridgeRequest(id: 1, type: "neverSave", origin: "https://accounts.example.co.uk"))
        #expect(vault.neverSave == ["example.co.uk"])
        #expect(await saveCheck("a", "b", origin: "https://shop.example.co.uk").action == "none")
    }

    @Test func neverSaveReportsAFailedWrite() async {
        vault.neverSaveFails = true
        #expect(await handler.handle(BridgeRequest(id: 1, type: "neverSave", origin: "https://example.com")) == .failure(1, .badRequest))
        vault.isUnlocked = false
        #expect(await handler.handle(BridgeRequest(id: 1, type: "neverSave", origin: "https://example.com")) == .failure(1, .locked))
        #expect(vault.neverSave.isEmpty)
    }

    @Test func saveRequestsRefuseNonWebOrigins() async {
        let id = UUID()
        for origin in ["javascript:alert(1)", "ftp://x.com", "foo", "file:///etc/passwd", "https://"] {
            for type in ["saveCheck", "save", "update", "neverSave"] {
                let response = await handler.handle(BridgeRequest(id: 1, type: type, origin: origin, itemID: id, username: "a", password: "pw"))
                #expect(response == .failure(1, .badRequest))
            }
        }
        #expect(vault.saved.isEmpty && vault.updated.isEmpty && vault.neverSave.isEmpty)
    }

    @Test func updateKeepsALoginInItsOwnVault() async {
        let work = BridgeVaultItem(item: VaultItem(title: "GitHub", content: .login(Login(username: "jane", password: "old", urls: [LoginURL("https://github.com")]))),
                                   vaultID: vault.otherVaultID, vaultName: "Work", vaultColorIndex: 1)
        vault.logins = [work]
        let response = await handler.handle(BridgeRequest(id: 1, type: "update", origin: "https://github.com", itemID: work.item.id, password: "new"))
        #expect(response.ok && vault.updated.map(\.0) == [work.item.id] && vault.saved.isEmpty)
    }

    @Test func saveCheckUpdatesTheMostRecentlyUsedSameUserLogin() async {
        let first = login("First", url: "https://github.com")
        let second = login("Second", url: "https://github.com")
        vault.logins = [first, second]
        #expect(await saveCheck("jane", "changed").itemID == first.item.id)
    }
}
