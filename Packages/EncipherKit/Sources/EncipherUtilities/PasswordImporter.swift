import EncipherModels
import Foundation

public enum PasswordImportError: Error, Equatable, Sendable {
    case tooLarge
    case notText
    case empty
    /// No column that looks like a password or a note.
    case unrecognizedColumns([String])
}

public struct PasswordImport: Sendable {
    public enum Source: String, Sendable {
        case chrome = "Chrome or Edge"
        case applePasswords = "Apple Passwords"
        case firefox = "Firefox"
        case bitwarden = "Bitwarden"
        case onePassword = "1Password"
        case generic = "CSV"
    }

    public struct SkippedRow: Equatable, Sendable {
        /// 1-based, counting the header as row 1.
        public let row: Int
        public let reason: String
    }

    public let source: Source
    public let items: [VaultItem]
    public let skipped: [SkippedRow]
}

/// Reads password-manager and browser CSV exports. Columns are matched by name, so unknown
/// exporters with similar headers work too.
public enum PasswordImporter {
    private enum Field: CaseIterable {
        case title, url, username, password, notes, totp, favorite, tags, folder, type, archived

        var aliases: [String] {
            switch self {
            case .title: ["title", "name"]
            case .url: ["url", "login_uri", "website", "web site", "login url"]
            case .username: ["username", "login_username", "user name", "email"]
            case .password: ["password", "login_password"]
            case .notes: ["notes", "note", "extra", "comments"]
            case .totp: ["otpauth", "login_totp", "totp", "one-time password"]
            case .favorite: ["favorite", "favourite"]
            case .tags: ["tags"]
            case .folder: ["folder", "grouping"]
            case .type: ["type"]
            case .archived: ["archived"]
            }
        }
    }

    /// Far beyond any real export; stops a hostile file from exhausting memory.
    public static let maximumFileSize = 20 * 1024 * 1024

    public static func importCSV(_ data: Data, now: Date = Date()) throws -> PasswordImport {
        guard data.count <= maximumFileSize else { throw PasswordImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw PasswordImportError.notText }
        let rows = CSVParser.parse(text)
        guard let header = rows.first else { throw PasswordImportError.empty }

        let normalized = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var columns: [Field: Int] = [:]
        for field in Field.allCases {
            if let index = normalized.firstIndex(where: field.aliases.contains) {
                columns[field] = index
            }
        }
        guard columns[.password] != nil || columns[.notes] != nil else {
            throw PasswordImportError.unrecognizedColumns(header)
        }

        var items: [VaultItem] = []
        var skipped: [PasswordImport.SkippedRow] = []
        for (offset, row) in rows.dropFirst().enumerated() {
            func value(_ field: Field) -> String {
                guard let index = columns[field], index < row.count else { return "" }
                return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let item = makeItem(value: value, splitURLs: normalized.contains("login_uri"), now: now) {
                items.append(item)
            } else {
                skipped.append(.init(row: offset + 2, reason: "No title, website, username, password or note."))
            }
        }
        return PasswordImport(source: detectSource(normalized), items: items, skipped: skipped)
    }

    private static func makeItem(value: (Field) -> String, splitURLs: Bool, now: Date) -> VaultItem? {
        let urls = (splitURLs ? value(.url).split(separator: ",").map(String.init) : [value(.url)])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let username = value(.username)
        let password = value(.password)
        let notes = value(.notes)
        let isNote = value(.type).lowercased() == "note"
            || (password.isEmpty && username.isEmpty && urls.isEmpty && !notes.isEmpty)

        guard isNote || !(password.isEmpty && username.isEmpty && urls.isEmpty) else { return nil }

        var title = value(.title)
        if title.isEmpty {
            title = urls.first.flatMap { URL(string: $0.contains("://") ? $0 : "https://\($0)")?.host() }
                ?? (username.isEmpty ? "Untitled" : username)
        }

        var tags = value(.tags)
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if isTrue(value(.archived)) { tags.append("Archived") }

        var customFields: [CustomField] = []
        let content: ItemContent
        if isNote {
            content = .secureNote
        } else {
            let totpInput = value(.totp)
            let totp = parseTOTP(totpInput)
            if totp == nil && !totpInput.isEmpty {
                customFields.append(CustomField(label: "One-time code setup", value: totpInput, isConcealed: true))
            }
            content = .login(Login(username: username, password: password, urls: urls.map { LoginURL($0) }, totp: totp))
        }

        return VaultItem(
            title: title,
            content: content,
            folder: value(.folder).isEmpty ? nil : value(.folder),
            tags: tags,
            isFavorite: isTrue(value(.favorite)),
            notes: notes,
            customFields: customFields,
            createdAt: now,
            modifiedAt: now
        )
    }

    private static func parseTOTP(_ input: String) -> TOTPConfig? {
        guard !input.isEmpty else { return nil }
        if input.lowercased().hasPrefix("otpauth://") {
            return try? OTPAuthURI(input).config
        }
        guard let secret = Base32.decode(input), !secret.isEmpty else { return nil }
        return TOTPConfig(secret: secret)
    }

    private static func isTrue(_ value: String) -> Bool {
        ["1", "true", "yes", "y"].contains(value.lowercased())
    }

    private static func detectSource(_ header: [String]) -> PasswordImport.Source {
        let columns = Set(header)
        if columns.contains("login_password") { return .bitwarden }
        if columns.contains("httprealm") { return .firefox }
        if columns.contains("archived") && columns.contains("otpauth") { return .onePassword }
        if columns.contains("otpauth") { return .applePasswords }
        if columns.isSuperset(of: ["name", "url", "username", "password"]) { return .chrome }
        return .generic
    }
}
