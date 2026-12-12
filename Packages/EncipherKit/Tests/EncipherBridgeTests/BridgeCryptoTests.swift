import CryptoKit
import EncipherUtilities
import Foundation
import Testing
@testable import EncipherBridge

struct BridgeVectors: Codable, Equatable {
    var appPrivateKey: Data
    var appPublicKey: Data
    var extensionPrivateKey: Data
    var extensionPublicKey: Data
    var pairingCode: [String]
    var sessionKey: Data
    var pairID: String
    var seq: UInt64
    var nonce: Data
    var plaintext: String
    var ciphertext: Data
}

/// The fixture is shared with the extension's tests, so both implementations must agree byte for byte.
@Suite struct BridgeVectorTests {
    static let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/bridge-vectors.json")

    static func compute() throws -> BridgeVectors {
        let app = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x11, count: 32))
        let ext = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x22, count: 32))
        let appPub = app.publicKey.rawRepresentation
        let extPub = ext.publicKey.rawRepresentation
        let key = try BridgeKeys.sessionKey(privateKey: app, peerPublicKey: extPub, appPublicKey: appPub, extensionPublicKey: extPub)
        let plaintext = #"{"id":7,"type":"status"}"#
        let nonce = Data(repeating: 0x33, count: 12)
        let envelope = try BridgeCipher.seal(Data(plaintext.utf8), key: key, direction: .request, pairID: "test-pair", seq: 7,
                                             nonce: AES.GCM.Nonce(data: nonce))
        return BridgeVectors(
            appPrivateKey: app.rawRepresentation, appPublicKey: appPub,
            extensionPrivateKey: ext.rawRepresentation, extensionPublicKey: extPub,
            pairingCode: PairingCode.words(appPublicKey: appPub, extensionPublicKey: extPub, wordlist: try PasswordGenerator.wordlist()),
            sessionKey: key.withUnsafeBytes { Data($0) }, pairID: "test-pair", seq: 7, nonce: nonce,
            plaintext: plaintext, ciphertext: envelope.ciphertext
        )
    }

    @Test func matchesFixture() throws {
        let computed = try Self.compute()
        if ProcessInfo.processInfo.environment["WRITE_BRIDGE_VECTORS"] != nil {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(computed).write(to: Self.url)
        }
        let fixture = try JSONDecoder().decode(BridgeVectors.self, from: Data(contentsOf: Self.url))
        #expect(fixture == computed)
    }

    @Test func extensionSideDerivesTheSameKey() throws {
        let vectors = try Self.compute()
        let ext = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: vectors.extensionPrivateKey)
        let key = try BridgeKeys.sessionKey(privateKey: ext, peerPublicKey: vectors.appPublicKey,
                                            appPublicKey: vectors.appPublicKey, extensionPublicKey: vectors.extensionPublicKey)
        #expect(key.withUnsafeBytes { Data($0) } == vectors.sessionKey)
    }

    @Test func pairingCodeIsFourWords() throws {
        #expect(try Self.compute().pairingCode.count == 4)
    }
}

@Suite struct BridgeChannelTests {
    let key = SymmetricKey(size: .bits256)

    func request(_ seq: UInt64, pairID: String = "p1") throws -> Envelope {
        try BridgeCipher.seal(Data("hi".utf8), key: key, direction: .request, pairID: pairID, seq: seq)
    }

    @Test func opensANewerRequestAndRemembersItsSequence() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 4)
        #expect(try channel.openRequest(request(5)) == Data("hi".utf8))
        #expect(channel.lastSeq == 5)
    }

    @Test func rejectsAReplay() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 0)
        let envelope = try request(1)
        _ = try channel.openRequest(envelope)
        #expect(throws: BridgeCipher.Error.badMessage) { try channel.openRequest(envelope) }
    }

    @Test func rejectsOlderSequenceAfterNewer() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 0)
        let older = try request(1)
        _ = try channel.openRequest(request(2))
        #expect(throws: BridgeCipher.Error.badMessage) { try channel.openRequest(older) }
    }

    @Test func rejectsTamperedCiphertext() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 0)
        var envelope = try request(1)
        envelope.ciphertext[envelope.ciphertext.startIndex] ^= 1
        #expect(throws: BridgeCipher.Error.badMessage) { try channel.openRequest(envelope) }
    }

    @Test func rejectsAnotherPairing() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 0)
        #expect(throws: BridgeCipher.Error.badMessage) { try channel.openRequest(request(1, pairID: "p2")) }
    }

    @Test func aResponseCannotBePassedOffAsARequest() throws {
        var channel = BridgeChannel(pairID: "p1", key: key, lastSeq: 0)
        let response = try channel.sealResponse(Data("hi".utf8), seq: 1)
        #expect(throws: BridgeCipher.Error.badMessage) { try channel.openRequest(response) }
        #expect(try BridgeCipher.open(response, key: key, direction: .response) == Data("hi".utf8))
    }
}
