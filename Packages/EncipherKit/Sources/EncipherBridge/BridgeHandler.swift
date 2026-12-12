import EncipherAutoFillCore
import EncipherModels
import EncipherUtilities
import Foundation

public struct BridgeVaultItem: Equatable, Sendable {
    public let item: VaultItem
    public let vaultID: UUID
    public let vaultName: String
    public let vaultColorIndex: Int

    public init(item: VaultItem, vaultID: UUID, vaultName: String, vaultColorIndex: Int) {
        self.item = item
        self.vaultID = vaultID
        self.vaultName = vaultName
        self.vaultColorIndex = vaultColorIndex
    }
}

@MainActor
public protocol BridgeVault: AnyObject {
    var isUnlocked: Bool { get }
    var appVersion: String { get }
    func requestUnlock()
    func lock()
    /// Logins in every vault, recently used first.
    func allLogins() async -> [BridgeVaultItem]
    func search(_ query: String) async -> [BridgeVaultItem]
    /// Asks before a login is released on a site it isn't saved for.
    func confirmFill(title: String, savedFor: String, on origin: String) async -> Bool
    func markUsed(_ id: UUID)
    func copySecret(_ value: String, itemID: UUID)
    func vaultSummaries() -> [BridgeVaultSummary]
    func saveLogin(_ login: Login, title: String, inVault: UUID?) async throws -> UUID
    func updatePassword(itemID: UUID, password: String) async throws
    /// Generates with the item editor's defaults and records it in the generator history.
    func generatePassword() async throws -> String
    func isNeverSave(_ domain: String) async -> Bool
    func addNeverSave(_ domain: String) async throws
}

@MainActor
public final class BridgeHandler {
    public static let resultLimit = 50

    private let vault: any BridgeVault
    private let matcher: DomainMatcher
    private let now: () -> Date

    public init(vault: any BridgeVault, matcher: DomainMatcher, now: @escaping () -> Date = Date.init) {
        self.vault = vault
        self.matcher = matcher
        self.now = now
    }

    public func handle(_ request: BridgeRequest) async -> BridgeResponse {
        let id = request.id
        switch request.type {
        case "status":
            return BridgeResponse(id: id, state: vault.isUnlocked ? "unlocked" : "locked", appVersion: vault.appVersion)
        case "unlock":
            vault.requestUnlock()
            return BridgeResponse(id: id)
        case "lock":
            vault.lock()
            return BridgeResponse(id: id)
        default:
            break
        }
        guard vault.isUnlocked else { return .failure(id, .locked) }

        switch request.type {
        case "suggestions":
            guard let origin = request.origin else { return .failure(id, .badRequest) }
            return BridgeResponse(id: id, items: Self.summaries(await vault.allLogins().filter { isSaved($0.item, for: origin) }))
        case "search":
            return BridgeResponse(id: id, items: Self.summaries(await vault.search(request.query ?? "")))
        case "reveal":
            guard let itemID = request.itemID, let origin = request.origin, let fields = request.fields else { return .failure(id, .badRequest) }
            guard let entry = await entry(itemID), case .login(let login) = entry.item.content else { return .failure(id, .notFound) }
            if !isSaved(entry.item, for: origin) {
                guard await vault.confirmFill(title: entry.item.title, savedFor: login.urls.first?.value ?? "", on: origin) else {
                    return .failure(id, .declined)
                }
                guard vault.isUnlocked else { return .failure(id, .locked) }
            }
            vault.markUsed(itemID)
            return BridgeResponse(id: id, values: values(fields, of: login))
        case "totp":
            guard let itemID = request.itemID else { return .failure(id, .badRequest) }
            guard let entry = await entry(itemID), case .login(let login) = entry.item.content, let totp = login.totp,
                  let code = try? TOTP.code(for: totp, at: now())
            else { return .failure(id, .notFound) }
            return BridgeResponse(id: id, values: [Field.totp.rawValue: code], secondsRemaining: TOTP.secondsRemaining(for: totp, at: now()))
        case "copy":
            guard let itemID = request.itemID, let field = request.field else { return .failure(id, .badRequest) }
            guard let entry = await entry(itemID), case .login(let login) = entry.item.content,
                  let value = values([field], of: login)[field.rawValue]
            else { return .failure(id, .notFound) }
            vault.copySecret(value, itemID: itemID)
            return BridgeResponse(id: id)
        case "vaults":
            return BridgeResponse(id: id, vaults: vault.vaultSummaries())
        case "saveCheck":
            guard let origin = request.origin.flatMap(validOrigin), let username = request.username, let password = request.password else { return .failure(id, .badRequest) }
            return await saveCheck(id, origin: origin, username: username, password: password)
        case "save":
            guard let origin = request.origin.flatMap(validOrigin), let password = request.password, !password.isEmpty else { return .failure(id, .badRequest) }
            if let vaultID = request.vaultID, !vault.vaultSummaries().contains(where: { $0.vaultID == vaultID }) { return .failure(id, .notFound) }
            guard let title = matcher.registrableDomain(of: origin) else { return .failure(id, .badRequest) }
            let login = Login(username: request.username ?? "", password: password, urls: [LoginURL(origin)])
            guard let itemID = try? await vault.saveLogin(login, title: title, inVault: request.vaultID) else { return .failure(id, .badRequest) }
            return BridgeResponse(id: id, itemID: itemID)
        case "update":
            guard let itemID = request.itemID, let origin = request.origin.flatMap(validOrigin), let password = request.password, !password.isEmpty else { return .failure(id, .badRequest) }
            guard let entry = await entry(itemID), isSaved(entry.item, for: origin) else { return .failure(id, .notFound) }
            guard (try? await vault.updatePassword(itemID: itemID, password: password)) != nil else { return .failure(id, .badRequest) }
            vault.markUsed(itemID)
            return BridgeResponse(id: id)
        case "generate":
            guard let password = try? await vault.generatePassword() else { return .failure(id, .badRequest) }
            return BridgeResponse(id: id, password: password)
        case "neverSave":
            guard let origin = request.origin.flatMap(validOrigin), let domain = matcher.registrableDomain(of: origin) else { return .failure(id, .badRequest) }
            guard (try? await vault.addNeverSave(domain)) != nil else { return .failure(id, vault.isUnlocked ? .badRequest : .locked) }
            return BridgeResponse(id: id)
        default:
            return .failure(id, .unsupported)
        }
    }

    private func saveCheck(_ id: Int, origin: String, username: String, password: String) async -> BridgeResponse {
        guard !password.isEmpty else { return BridgeResponse(id: id, action: "none") }
        if let domain = matcher.registrableDomain(of: origin), await vault.isNeverSave(domain) { return BridgeResponse(id: id, action: "none") }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sameUser = await vault.allLogins().filter { entry in
            guard case .login(let login) = entry.item.content, isSaved(entry.item, for: origin) else { return false }
            return login.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name
        }
        if sameUser.contains(where: { if case .login(let login) = $0.item.content { login.password == password } else { false } }) {
            return BridgeResponse(id: id, action: "none")
        }
        guard let existing = sameUser.first else { return BridgeResponse(id: id, action: "save") }
        return BridgeResponse(id: id, action: "update", itemID: existing.item.id)
    }

    private func validOrigin(_ origin: String) -> String? {
        guard let url = URL(string: origin.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false else { return nil }
        return origin
    }

    private func entry(_ id: UUID) async -> BridgeVaultItem? {
        await vault.allLogins().first { $0.item.id == id }
    }

    private func isSaved(_ item: VaultItem, for origin: String) -> Bool {
        !matcher.logins(in: [item], matching: origin).isEmpty
    }

    private func values(_ fields: [Field], of login: Login) -> [String: String] {
        var result: [String: String] = [:]
        for field in fields {
            switch field {
            case .username: result[field.rawValue] = login.username
            case .password: result[field.rawValue] = login.password
            case .totp: result[field.rawValue] = login.totp.flatMap { try? TOTP.code(for: $0, at: now()) }
            }
        }
        return result
    }

    private static func summaries(_ entries: [BridgeVaultItem]) -> [BridgeItem] {
        entries.prefix(resultLimit).compactMap { entry in
            guard case .login(let login) = entry.item.content else { return nil }
            return BridgeItem(itemID: entry.item.id, vaultID: entry.vaultID, vaultName: entry.vaultName,
                              vaultColorIndex: entry.vaultColorIndex, title: entry.item.title, username: login.username,
                              url: login.urls.first?.value, hasTOTP: login.totp != nil)
        }
    }
}
