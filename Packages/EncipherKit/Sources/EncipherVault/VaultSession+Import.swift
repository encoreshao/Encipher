import EncipherModels
import Foundation

public struct ImportSummary: Equatable, Sendable {
    public let imported: Int
    public let duplicates: Int
}

extension VaultSession {
    /// Saves imported items, skipping ones already in the vault or repeated in the import.
    /// Never overwrites: an item whose ID is taken by a different item is saved under a new ID.
    @discardableResult
    public func importItems(_ items: [VaultItem], intoVault vaultID: UUID? = nil, now: Date = Date()) throws -> ImportSummary {
        let session = try requireUnlocked()
        let target = vaultID ?? session.header.vaultID
        let existing = try self.items(inVault: target)
        var seen = Set(existing.map(Self.duplicateKey))
        var imported = 0
        var duplicates = 0
        // Vault profiles hold keys; they only ever come from the vault itself, never an import.
        for item in items where item.vaultProfile == nil {
            guard seen.insert(Self.duplicateKey(item)).inserted else {
                duplicates += 1
                continue
            }
            let isIDTaken = (try? self.item(id: item.id)) != nil || session.items[item.id] != nil
            try save(isIDTaken ? Self.withNewID(item) : item, inVault: target, now: now)
            imported += 1
        }
        return ImportSummary(imported: imported, duplicates: duplicates)
    }

    private static func duplicateKey(_ item: VaultItem) -> String {
        let parts: [String] = switch item.content {
        case .login(let login):
            ["login", login.urls.first?.value.lowercased() ?? item.title.lowercased(), login.username, login.password]
        case .passkey(let passkey):
            ["passkey", passkey.relyingPartyID, passkey.credentialID.base64EncodedString()]
        case .card(let card):
            ["card", card.number.filter(\.isNumber)]
        case .identity(let identity):
            ["identity", identity.fullName.lowercased(), identity.email.lowercased()]
        case .vault(let profile):
            ["vault", profile.vaultID.uuidString]
        case .secureNote:
            ["note", item.title.lowercased(), item.notes]
        case .unsupported(let content):
            ["unsupported", content.type, item.title.lowercased()]
        }
        return parts.joined(separator: "\u{1F}")
    }

    private static func withNewID(_ item: VaultItem) -> VaultItem {
        VaultItem(
            title: item.title,
            content: item.content,
            folder: item.folder,
            tags: item.tags,
            isFavorite: item.isFavorite,
            notes: item.notes,
            customFields: item.customFields,
            passwordHistory: item.passwordHistory,
            createdAt: item.createdAt,
            modifiedAt: item.modifiedAt
        )
    }
}
