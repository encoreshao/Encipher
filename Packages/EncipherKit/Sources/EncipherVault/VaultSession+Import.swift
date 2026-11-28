import EncipherModels
import Foundation

public struct ImportSummary: Equatable, Sendable {
    public let imported: Int
    public let duplicates: Int
}

extension VaultSession {
    /// Saves imported items, skipping ones already in the vault or repeated in the import.
    @discardableResult
    public func importItems(_ items: [VaultItem], now: Date = Date()) throws -> ImportSummary {
        var seen = Set(try requireUnlocked().items.values.map(Self.duplicateKey))
        var imported = 0
        var duplicates = 0
        for item in items {
            guard seen.insert(Self.duplicateKey(item)).inserted else {
                duplicates += 1
                continue
            }
            try save(item, now: now)
            imported += 1
        }
        return ImportSummary(imported: imported, duplicates: duplicates)
    }

    private static func duplicateKey(_ item: VaultItem) -> String {
        switch item.content {
        case .login(let login):
            ["login", login.urls.first?.value.lowercased() ?? item.title.lowercased(), login.username, login.password]
                .joined(separator: "\u{1F}")
        case .secureNote:
            ["note", item.title.lowercased(), item.notes].joined(separator: "\u{1F}")
        default:
            item.id.uuidString
        }
    }
}
