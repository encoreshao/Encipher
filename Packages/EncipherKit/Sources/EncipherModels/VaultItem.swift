import Foundation

public struct VaultItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var content: ItemContent
    /// nil when the item isn't in a folder.
    public var folder: String?
    public var tags: [String]
    public var isFavorite: Bool
    public var notes: String
    public var customFields: [CustomField]
    public var passwordHistory: [PasswordHistoryEntry]
    public var createdAt: Date
    public var modifiedAt: Date
    /// Increases with every saved change; sync uses it to refuse replayed older versions.
    public var revision: Int
    /// When the item was moved to Recently Deleted; nil for a live item.
    public var trashedAt: Date?
    /// Password health warnings the user dismissed for this item's current password.
    public var ignoredWarnings: [String] = []
    var unknownFields: [UnknownField] = []

    public init(
        id: UUID = UUID(),
        title: String,
        content: ItemContent,
        folder: String? = nil,
        tags: [String] = [],
        isFavorite: Bool = false,
        notes: String = "",
        customFields: [CustomField] = [],
        passwordHistory: [PasswordHistoryEntry] = [],
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        revision: Int = 0,
        trashedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.folder = folder
        self.tags = tags
        self.isFavorite = isFavorite
        self.notes = notes
        self.customFields = customFields
        self.passwordHistory = passwordHistory
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.revision = revision
        self.trashedAt = trashedAt
    }
}

extension VaultItem {
    enum CodingKeys: String, CodingKey {
        case id, title, content, folder, tags, isFavorite, notes, customFields, passwordHistory, createdAt, modifiedAt, revision, trashedAt, ignoredWarnings
    }

    /// Fields other than the identity, title and content are optional when reading, so items saved
    /// by older versions still open after new fields are added. New fields must follow suit.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let now = Date()
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            title: try c.decode(String.self, forKey: .title),
            content: try c.decode(ItemContent.self, forKey: .content),
            folder: try c.decodeIfPresent(String.self, forKey: .folder),
            tags: try c.decodeIfPresent([String].self, forKey: .tags) ?? [],
            isFavorite: try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false,
            notes: try c.decodeIfPresent(String.self, forKey: .notes) ?? "",
            customFields: try c.decodeIfPresent([CustomField].self, forKey: .customFields) ?? [],
            passwordHistory: try c.decodeIfPresent([PasswordHistoryEntry].self, forKey: .passwordHistory) ?? [],
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? now,
            modifiedAt: try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? now,
            revision: try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0,
            trashedAt: try c.decodeIfPresent(Date.self, forKey: .trashedAt)
        )
        ignoredWarnings = try c.decodeIfPresent([String].self, forKey: .ignoredWarnings) ?? []
        unknownFields = try JSONValue(from: decoder).fields(missingFrom: knownFields())
    }

    public func encode(to encoder: any Encoder) throws {
        guard unknownFields.isEmpty else {
            try unknownFields.reduce(knownFields()) { $0.inserting($1.value, at: $1.path[...]) }.encode(to: encoder)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(content, forKey: .content)
        try c.encodeIfPresent(folder, forKey: .folder)
        try c.encode(tags, forKey: .tags)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(notes, forKey: .notes)
        try c.encode(customFields, forKey: .customFields)
        try c.encode(passwordHistory, forKey: .passwordHistory)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt)
        try c.encode(revision, forKey: .revision)
        try c.encodeIfPresent(trashedAt, forKey: .trashedAt)
        if !ignoredWarnings.isEmpty { try c.encode(ignoredWarnings, forKey: .ignoredWarnings) }
    }

    private func knownFields() throws -> JSONValue {
        var known = self
        known.unknownFields = []
        return try JSONDecoder().decode(JSONValue.self, from: ItemCodec.jsonEncoder().encode(known))
    }

    /// A new live item with the same content, for when its ID is taken or it moves to another vault.
    public func withNewID() -> VaultItem {
        var copy = VaultItem(
            title: title, content: content, folder: folder, tags: tags, isFavorite: isFavorite, notes: notes,
            customFields: customFields, passwordHistory: passwordHistory, createdAt: createdAt, modifiedAt: modifiedAt
        )
        copy.ignoredWarnings = ignoredWarnings
        copy.unknownFields = unknownFields
        return copy
    }
}

extension Date {
    /// Item dates are stored as whole milliseconds; rounding before saving makes a
    /// decrypted item compare equal to the one that was saved.
    public var roundedToMilliseconds: Date {
        Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

public enum ItemContent: Equatable, Sendable {
    case login(Login)
    case passkey(PasskeyRecord)
    case secureNote
    case card(Card)
    case identity(Identity)
    /// Bookkeeping, never shown as an item: a vault's name and colour, and for an additional
    /// vault its key. Kept in the main vault, so it is encrypted and synced like any item.
    case vault(VaultProfile)
    /// A type added by a newer version of Encipher, kept as stored so saving the item here doesn't lose it.
    case unsupported(UnsupportedContent)
}

public struct UnsupportedContent: Equatable, Sendable {
    public let type: String
    public let value: JSONValue

    public init(type: String, value: JSONValue) {
        self.type = type
        self.value = value
    }
}

extension ItemContent: Codable {
    /// Mirrors the known cases so their stored format stays the one Swift synthesises.
    private enum Known: Codable {
        case login(Login)
        case passkey(PasskeyRecord)
        case secureNote
        case card(Card)
        case identity(Identity)
        case vault(VaultProfile)
    }

    private static let knownTypes: Set<String> = ["login", "passkey", "secureNote", "card", "identity", "vault"]

    private struct TypeKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: TypeKey.self)
        if container.allKeys.count == 1, let key = container.allKeys.first, !Self.knownTypes.contains(key.stringValue) {
            self = .unsupported(UnsupportedContent(type: key.stringValue, value: try container.decode(JSONValue.self, forKey: key)))
            return
        }
        self = switch try Known(from: decoder) {
        case .login(let value): .login(value)
        case .passkey(let value): .passkey(value)
        case .secureNote: .secureNote
        case .card(let value): .card(value)
        case .identity(let value): .identity(value)
        case .vault(let value): .vault(value)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        let known: Known
        switch self {
        case .login(let value): known = .login(value)
        case .passkey(let value): known = .passkey(value)
        case .secureNote: known = .secureNote
        case .card(let value): known = .card(value)
        case .identity(let value): known = .identity(value)
        case .vault(let value): known = .vault(value)
        case .unsupported(let content):
            var container = encoder.container(keyedBy: TypeKey.self)
            try container.encode(content.value, forKey: TypeKey(stringValue: content.type))
            return
        }
        try known.encode(to: encoder)
    }
}

public struct VaultProfile: Codable, Equatable, Sendable {
    public var vaultID: UUID
    public var name: String
    public var colorIndex: Int
    public var website: String?
    /// An image to use as the vault's icon instead of the website's own.
    public var logoURL: String?
    /// The position the user gave the vault; nil until they reorder.
    public var sortOrder: Int?
    /// The additional vault's 256-bit key; nil for the main vault, whose key comes from the password.
    public var key: Data?

    public init(vaultID: UUID, name: String, colorIndex: Int, website: String? = nil, logoURL: String? = nil, sortOrder: Int? = nil, key: Data?) {
        self.vaultID = vaultID
        self.name = name
        self.colorIndex = colorIndex
        self.website = website
        self.logoURL = logoURL
        self.sortOrder = sortOrder
        self.key = key
    }
}

extension VaultItem {
    public var vaultProfile: VaultProfile? {
        if case .vault(let profile) = content { profile } else { nil }
    }
}

public enum URLMatchMode: String, Codable, Sendable {
    /// Same registrable domain (eTLD+1): accounts.google.com ↔ google.com.
    case domain
    /// Same host and port.
    case host
    /// Candidate URL starts with the stored URL.
    case startsWith
    /// Never offered for AutoFill.
    case never
}

public struct LoginURL: Codable, Equatable, Sendable, ExpressibleByStringLiteral {
    public var value: String
    /// nil means the default, `.domain`.
    public var matchMode: URLMatchMode?

    public init(_ value: String, matchMode: URLMatchMode? = nil) {
        self.value = value
        self.matchMode = matchMode
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }
}

public struct Login: Codable, Equatable, Sendable {
    public var username: String
    public var password: String
    public var urls: [LoginURL]
    public var totp: TOTPConfig?

    public init(username: String, password: String, urls: [LoginURL] = [], totp: TOTPConfig? = nil) {
        self.username = username
        self.password = password
        self.urls = urls
        self.totp = totp
    }
}

public struct PasskeyRecord: Codable, Equatable, Sendable {
    public var relyingPartyID: String
    public var credentialID: Data
    public var userHandle: Data
    public var username: String
    /// P-256 private key, raw representation.
    public var privateKey: Data

    public init(relyingPartyID: String, credentialID: Data, userHandle: Data, username: String, privateKey: Data) {
        self.relyingPartyID = relyingPartyID
        self.credentialID = credentialID
        self.userHandle = userHandle
        self.username = username
        self.privateKey = privateKey
    }
}

public struct Card: Codable, Equatable, Sendable {
    public var cardholderName: String
    public var number: String
    public var expiryMonth: Int?
    public var expiryYear: Int?
    public var securityCode: String

    public init(cardholderName: String, number: String, expiryMonth: Int? = nil, expiryYear: Int? = nil, securityCode: String = "") {
        self.cardholderName = cardholderName
        self.number = number
        self.expiryMonth = expiryMonth
        self.expiryYear = expiryYear
        self.securityCode = securityCode
    }
}

public struct Identity: Codable, Equatable, Sendable {
    public var fullName: String
    public var email: String
    public var phone: String
    public var address: String

    public init(fullName: String, email: String = "", phone: String = "", address: String = "") {
        self.fullName = fullName
        self.email = email
        self.phone = phone
        self.address = address
    }
}

public struct TOTPConfig: Codable, Equatable, Sendable {
    public enum Algorithm: String, Codable, Sendable { case sha1, sha256, sha512 }

    public var secret: Data
    public var algorithm: Algorithm
    public var digits: Int
    public var period: Int

    public init(secret: Data, algorithm: Algorithm = .sha1, digits: Int = 6, period: Int = 30) {
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
    }
}

public struct CustomField: Codable, Equatable, Sendable {
    public var label: String
    public var value: String
    public var isConcealed: Bool

    public init(label: String, value: String, isConcealed: Bool = false) {
        self.label = label
        self.value = value
        self.isConcealed = isConcealed
    }
}

public struct PasswordHistoryEntry: Codable, Equatable, Sendable {
    public var password: String
    public var retiredAt: Date

    public init(password: String, retiredAt: Date) {
        self.password = password
        self.retiredAt = retiredAt
    }
}
