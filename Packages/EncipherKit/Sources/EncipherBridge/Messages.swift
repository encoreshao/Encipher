import Foundation

public enum BridgeProtocol {
    public static let version = 1
}

/// Unencrypted messages: pairing, and errors that arrive before a session key is known.
public struct ControlMessage: Codable, Equatable, Sendable {
    public var v: Int
    public var type: String
    public var browser: String?
    public var pairID: String?
    public var publicKey: Data?

    public init(v: Int = BridgeProtocol.version, type: String, browser: String? = nil, pairID: String? = nil, publicKey: Data? = nil) {
        self.v = v
        self.type = type
        self.browser = browser
        self.pairID = pairID
        self.publicKey = publicKey
    }
}

public struct Envelope: Codable, Equatable, Sendable {
    public var v: Int
    public var pairID: String
    public var seq: UInt64
    public var nonce: Data
    public var ciphertext: Data

    public init(v: Int, pairID: String, seq: UInt64, nonce: Data, ciphertext: Data) {
        self.v = v
        self.pairID = pairID
        self.seq = seq
        self.nonce = nonce
        self.ciphertext = ciphertext
    }
}

public enum BridgeIncoming: Equatable, Sendable {
    case control(ControlMessage)
    case envelope(Envelope)
    case invalid

    public init(_ data: Data) {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            self = .envelope(envelope)
        } else if let control = try? decoder.decode(ControlMessage.self, from: data) {
            self = .control(control)
        } else {
            self = .invalid
        }
    }
}

public enum Field: String, Codable, Sendable {
    case username, password, totp
}

/// `type` stays a string so an older app answers a newer request with `unsupported`.
public struct BridgeRequest: Codable, Equatable, Sendable {
    public var id: Int
    public var type: String
    public var origin: String?
    public var query: String?
    public var itemID: UUID?
    public var fields: [Field]?
    public var field: Field?
    public var username: String?
    public var password: String?
    public var vaultID: UUID?

    public init(id: Int, type: String, origin: String? = nil, query: String? = nil, itemID: UUID? = nil, fields: [Field]? = nil, field: Field? = nil,
                username: String? = nil, password: String? = nil, vaultID: UUID? = nil) {
        self.id = id
        self.type = type
        self.origin = origin
        self.query = query
        self.itemID = itemID
        self.fields = fields
        self.field = field
        self.username = username
        self.password = password
        self.vaultID = vaultID
    }
}

public enum BridgeError: String, Codable, Sendable {
    case locked, notFound, declined, unsupported, badRequest
}

public struct BridgeItem: Codable, Equatable, Sendable {
    public let itemID: UUID
    public let vaultID: UUID
    public let vaultName: String
    public let vaultColorIndex: Int
    public let title: String
    public let username: String
    public let url: String?
    public let hasTOTP: Bool
}

public struct BridgeVaultSummary: Codable, Equatable, Sendable {
    public let vaultID: UUID
    public let name: String
    public let colorIndex: Int
    public let isCurrent: Bool

    public init(vaultID: UUID, name: String, colorIndex: Int, isCurrent: Bool) {
        self.vaultID = vaultID
        self.name = name
        self.colorIndex = colorIndex
        self.isCurrent = isCurrent
    }
}

public struct BridgeResponse: Codable, Equatable, Sendable {
    public var id: Int
    public var ok: Bool
    public var error: BridgeError?
    public var state: String?
    public var appVersion: String?
    public var items: [BridgeItem]?
    public var values: [String: String]?
    public var secondsRemaining: Int?
    public var vaults: [BridgeVaultSummary]?
    public var action: String?
    public var itemID: UUID?
    public var password: String?

    public init(id: Int, ok: Bool = true, error: BridgeError? = nil, state: String? = nil, appVersion: String? = nil,
                items: [BridgeItem]? = nil, values: [String: String]? = nil, secondsRemaining: Int? = nil,
                vaults: [BridgeVaultSummary]? = nil, action: String? = nil, itemID: UUID? = nil, password: String? = nil) {
        self.id = id
        self.ok = ok
        self.error = error
        self.state = state
        self.appVersion = appVersion
        self.items = items
        self.values = values
        self.secondsRemaining = secondsRemaining
        self.vaults = vaults
        self.action = action
        self.itemID = itemID
        self.password = password
    }

    public static func failure(_ id: Int, _ error: BridgeError) -> BridgeResponse {
        BridgeResponse(id: id, ok: false, error: error)
    }
}
