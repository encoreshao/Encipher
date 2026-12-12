import CryptoKit
import Foundation

public enum PairingCode {
    public static func words(appPublicKey: Data, extensionPublicKey: Data, wordlist: [String]) -> [String] {
        let digest = Array(SHA256.hash(data: Data("encipher-pair-v1".utf8) + appPublicKey + extensionPublicKey))
        return (0..<4).map { i in wordlist[(Int(digest[2 * i]) << 8 | Int(digest[2 * i + 1])) % wordlist.count] }
    }
}

public enum BridgeKeys {
    public static func sessionKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerPublicKey: Data,
                                  appPublicKey: Data, extensionPublicKey: Data) throws -> SymmetricKey {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: appPublicKey + extensionPublicKey,
                                              sharedInfo: Data("encipher-bridge-v1".utf8), outputByteCount: 32)
    }
}

public enum BridgeDirection: String, Sendable {
    case request = "req"
    case response = "res"
}

public enum BridgeCipher {
    public enum Error: Swift.Error, Equatable {
        case badMessage
    }

    static func associatedData(_ direction: BridgeDirection, pairID: String, seq: UInt64) -> Data {
        var bigEndian = seq.bigEndian
        return Data(direction.rawValue.utf8) + Data(pairID.utf8) + Data(bytes: &bigEndian, count: 8)
    }

    public static func seal(_ plaintext: Data, key: SymmetricKey, direction: BridgeDirection, pairID: String, seq: UInt64,
                            nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Envelope {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce,
                                   authenticating: associatedData(direction, pairID: pairID, seq: seq))
        return Envelope(v: BridgeProtocol.version, pairID: pairID, seq: seq, nonce: Data(box.nonce), ciphertext: box.ciphertext + box.tag)
    }

    public static func open(_ envelope: Envelope, key: SymmetricKey, direction: BridgeDirection) throws -> Data {
        guard envelope.ciphertext.count >= 16 else { throw Error.badMessage }
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: envelope.nonce),
                                            ciphertext: envelope.ciphertext.dropLast(16), tag: envelope.ciphertext.suffix(16))
            return try AES.GCM.open(box, using: key,
                                    authenticating: associatedData(direction, pairID: envelope.pairID, seq: envelope.seq))
        } catch {
            throw Error.badMessage
        }
    }
}

/// One paired browser's session as the app sees it: requests must arrive with increasing numbers.
public struct BridgeChannel: Sendable {
    public let pairID: String
    private let key: SymmetricKey
    public private(set) var lastSeq: UInt64

    public init(pairID: String, key: SymmetricKey, lastSeq: UInt64) {
        self.pairID = pairID
        self.key = key
        self.lastSeq = lastSeq
    }

    public mutating func openRequest(_ envelope: Envelope) throws -> Data {
        guard envelope.v == BridgeProtocol.version, envelope.pairID == pairID, envelope.seq > lastSeq else {
            throw BridgeCipher.Error.badMessage
        }
        let plaintext = try BridgeCipher.open(envelope, key: key, direction: .request)
        lastSeq = envelope.seq
        return plaintext
    }

    public func sealResponse(_ plaintext: Data, seq: UInt64) throws -> Envelope {
        try BridgeCipher.seal(plaintext, key: key, direction: .response, pairID: pairID, seq: seq)
    }
}
