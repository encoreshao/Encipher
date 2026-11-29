import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

/// Vaults saved by earlier versions must keep opening. `Fixtures/vault-format-1.sqlite` was written
/// by format 1 of the app; never regenerate or edit it. When the format changes, add a new fixture
/// next to it and keep every old one passing.
@Suite struct UpgradeCompatibilityTests {
    private static let password = "correct horse battery"
    private static let policy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))

    @Test func vaultSavedByFormatOneStillOpens() async throws {
        let directory = try temporaryDirectory()
        let url = directory.appending(path: "vault.sqlite")
        let fixture = try #require(Bundle.module.url(forResource: "vault-format-1", withExtension: "sqlite", subdirectory: "Fixtures"))
        try FileManager.default.copyItem(at: fixture, to: url)

        let session = VaultSession(database: try VaultDatabase(url: url), autoLockInterval: nil, kdfPolicy: Self.policy)
        try await session.unlock(password: Self.password)

        #expect(try await session.undecryptableItemIDs().isEmpty)
        #expect(try await session.vaults().map(\.name) == ["Personal", "Work"])
        let items = try await session.items()
        #expect(items.map(\.title) == ["Bank", "GitHub", "Wi-Fi"])

        let github = try #require(items.first { $0.title == "GitHub" })
        guard case .login(let login) = github.content else { Issue.record("GitHub isn't a login"); return }
        #expect(login.username == "octocat")
        #expect(login.password == "hunter2-Secret")
        #expect(login.urls.map(\.value) == ["github.com"])
        #expect(login.totp != nil)
        #expect(github.folder == "Dev")
        #expect(github.passwordHistory.map(\.password) == ["old-Secret-1"])
        #expect(try await session.vaultID(ofItem: github.id) != session.vaultID())

        let wifi = try #require(items.first { $0.title == "Wi-Fi" })
        #expect(wifi.content == .secureNote)
        #expect(wifi.notes == "SSID: home")
    }

    @Test func itemsMissingNewerFieldsStillDecode() throws {
        let json = #"{"id":"6F2C3E2A-8C1B-4B7A-9E0D-1A2B3C4D5E6F","title":"Old","content":{"secureNote":{}}}"#
        let item = try JSONDecoder().decode(VaultItem.self, from: Data(json.utf8))
        #expect(item.title == "Old")
        #expect(item.folder == nil)
        #expect(item.tags.isEmpty)
        #expect(item.passwordHistory.isEmpty)
    }

    @Test func upgradingSnapshotsTheVaultFirst() throws {
        let directory = try temporaryDirectory()
        let url = directory.appending(path: "vault.sqlite")
        let fixture = try #require(Bundle.module.url(forResource: "vault-format-1", withExtension: "sqlite", subdirectory: "Fixtures"))
        try FileManager.default.copyItem(at: fixture, to: url)

        _ = try VaultDatabase(url: url)
        let snapshots = VaultDatabase.snapshots(in: directory.appending(path: "Snapshots"))
        #expect(snapshots.count == 1, "Opening an existing vault should leave a snapshot behind")
        let copy = try VaultDatabase(url: try #require(snapshots.first?.url))
        #expect(try copy.headers().count == 1)
    }

    @Test func movedVaultIsCopiedNotOverwritten() throws {
        let directory = try temporaryDirectory()
        let legacy = directory.appending(path: "Old/vault.sqlite")
        let current = directory.appending(path: "New/vault.sqlite")
        let fixture = try #require(Bundle.module.url(forResource: "vault-format-1", withExtension: "sqlite", subdirectory: "Fixtures"))
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture, to: legacy)

        #expect(try VaultDatabase.copyIfMissing(from: legacy, to: current))
        #expect(try VaultDatabase(url: current).headers().count == 1)
        #expect(FileManager.default.fileExists(atPath: legacy.path), "The original stays in place")
        #expect(try !VaultDatabase.copyIfMissing(from: legacy, to: current), "An existing vault is never replaced")

        let empty = directory.appending(path: "Empty/vault.sqlite")
        try FileManager.default.createDirectory(at: empty.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try VaultDatabase(url: empty)
        #expect(try VaultDatabase.copyIfMissing(from: legacy, to: empty), "An empty database (e.g. made by AutoFill) is filled")
        #expect(try VaultDatabase(url: empty).headers().count == 1)
    }

    /// Writes the fixture. Run once with ENCIPHER_WRITE_FIXTURE=1; never again for this format.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ENCIPHER_WRITE_FIXTURE"] == "1"))
    func writeFormatOneFixture() async throws {
        let output = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/vault-format-1.sqlite")
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let database = try VaultDatabase(url: output)
        let session = VaultSession(database: database, autoLockInterval: nil, kdfPolicy: Self.policy) {
            KDFParams(salt: Data(repeating: 7, count: KDFParams.saltLength), opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
        }
        _ = try await session.createVault(password: Self.password)
        let work = try await session.addVault(named: "Work", colorIndex: 1)
        var github = VaultItem(
            title: "GitHub",
            content: .login(Login(username: "octocat", password: "old-Secret-1", urls: ["github.com"], totp: TOTPConfig(secret: Data("12345678901234567890".utf8)))),
            folder: "Dev"
        )
        github = try await session.save(github, inVault: work)
        if case .login(var login) = github.content {
            login.password = "hunter2-Secret"
            github.content = .login(login)
        }
        try await session.save(github)
        try await session.save(VaultItem(title: "Bank", content: .login(Login(username: "alex", password: "bank-Secret"))))
        try await session.save(VaultItem(title: "Wi-Fi", content: .secureNote, notes: "SSID: home"))
        await session.lock()
    }

    private func temporaryDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "encipher-upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
