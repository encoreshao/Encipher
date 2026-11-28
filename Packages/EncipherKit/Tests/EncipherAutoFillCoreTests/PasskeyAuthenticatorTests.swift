import CryptoKit
import EncipherModels
import Foundation
import Testing
@testable import EncipherAutoFillCore

private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

@Suite struct CBORTests {
    @Test func encodesRFC8949Examples() {
        #expect(hex(CBOR.int(0).encoded) == "00")
        #expect(hex(CBOR.int(23).encoded) == "17")
        #expect(hex(CBOR.int(24).encoded) == "1818")
        #expect(hex(CBOR.int(1000).encoded) == "1903e8")
        #expect(hex(CBOR.int(-1).encoded) == "20")
        #expect(hex(CBOR.int(-7).encoded) == "26")
        #expect(hex(CBOR.int(-100).encoded) == "3863")
        #expect(hex(CBOR.text("IETF").encoded) == "6449455446")
        #expect(hex(CBOR.bytes(Data([1, 2, 3, 4])).encoded) == "4401020304")
        #expect(hex(CBOR.map([]).encoded) == "a0")
        #expect(hex(CBOR.map([(.int(1), .int(2)), (.int(3), .int(4))]).encoded) == "a201020304")
    }
}

@Suite struct PasskeyAuthenticatorTests {
    let rpID = "example.com"
    let userHandle = Data("user-123".utf8)

    private func register() throws -> PasskeyAuthenticator.Registration {
        try PasskeyAuthenticator.register(relyingPartyID: rpID, userName: "alice", userHandle: userHandle, supportedAlgorithms: [-7, -257])
    }

    /// Splits the attestation object we produce. Its layout is fixed: {"fmt": "none", "attStmt": {}, "authData": bytes}.
    private func authData(fromAttestation attestation: Data) throws -> Data {
        var prefix = Data([0xA3, 0x63])
        prefix.append(Data("fmt".utf8))
        prefix.append(0x64)
        prefix.append(Data("none".utf8))
        prefix.append(0x67)
        prefix.append(Data("attStmt".utf8))
        prefix.append(contentsOf: [0xA0, 0x68])
        prefix.append(Data("authData".utf8))
        try #require(attestation.starts(with: prefix))
        let rest = attestation.dropFirst(prefix.count)
        try #require(rest.first == 0x58)
        let length = Int(rest[rest.startIndex + 1])
        let body = Data(rest.dropFirst(2))
        try #require(body.count == length)
        return body
    }

    @Test func registrationProducesSpecCompliantAuthenticatorData() throws {
        let registration = try register()
        let data = try authData(fromAttestation: registration.attestationObject)

        #expect(data.prefix(32) == Data(SHA256.hash(data: Data(rpID.utf8))))
        #expect(data[32] == 0x5D) // UP | UV | BE | BS | AT
        #expect(data[33..<37] == Data([0, 0, 0, 0]))
        #expect(data[37..<53] == Data(count: 16))
        #expect(data[53..<55] == Data([0, 16]))
        #expect(Data(data[55..<71]) == registration.passkey.credentialID)

        let key = try P256.Signing.PrivateKey(rawRepresentation: registration.passkey.privateKey)
        let raw = key.publicKey.rawRepresentation
        var expectedCOSE = Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
        expectedCOSE.append(raw.prefix(32))
        expectedCOSE.append(contentsOf: [0x22, 0x58, 0x20])
        expectedCOSE.append(raw.suffix(32))
        #expect(Data(data[71...]) == expectedCOSE)
    }

    @Test func registrationStoresEverythingNeededToSignIn() throws {
        let registration = try register()
        #expect(registration.passkey.relyingPartyID == rpID)
        #expect(registration.passkey.userHandle == userHandle)
        #expect(registration.passkey.username == "alice")
        #expect(registration.passkey.credentialID.count == 16)
    }

    @Test func eachRegistrationIsUnique() throws {
        let a = try register()
        let b = try register()
        #expect(a.passkey.credentialID != b.passkey.credentialID)
        #expect(a.passkey.privateKey != b.passkey.privateKey)
    }

    @Test func rejectsRelyingPartiesWithoutES256() {
        #expect(throws: PasskeyError.unsupportedAlgorithm) {
            try PasskeyAuthenticator.register(relyingPartyID: rpID, userName: "a", userHandle: userHandle, supportedAlgorithms: [-257])
        }
    }

    @Test func assertionSignatureVerifiesWithRegisteredKey() throws {
        let registration = try register()
        let clientDataHash = Data(SHA256.hash(data: Data(#"{"type":"webauthn.get","challenge":"abc"}"#.utf8)))
        let assertion = try PasskeyAuthenticator.assert(registration.passkey, clientDataHash: clientDataHash)

        #expect(assertion.authenticatorData.count == 37)
        #expect(assertion.authenticatorData.prefix(32) == Data(SHA256.hash(data: Data(rpID.utf8))))
        #expect(assertion.authenticatorData[32] == 0x1D) // UP | UV | BE | BS
        #expect(assertion.credentialID == registration.passkey.credentialID)
        #expect(assertion.userHandle == userHandle)

        let publicKey = try P256.Signing.PrivateKey(rawRepresentation: registration.passkey.privateKey).publicKey
        let signature = try P256.Signing.ECDSASignature(derRepresentation: assertion.signature)
        #expect(publicKey.isValidSignature(signature, for: assertion.authenticatorData + clientDataHash))
        #expect(!publicKey.isValidSignature(signature, for: assertion.authenticatorData + Data(count: 32)))
    }

    @Test func assertionRejectsCorruptKey() {
        let broken = PasskeyRecord(relyingPartyID: rpID, credentialID: Data([1]), userHandle: userHandle,
                                   username: "a", privateKey: Data([1, 2, 3]))
        #expect(throws: PasskeyError.invalidPrivateKey) {
            try PasskeyAuthenticator.assert(broken, clientDataHash: Data(count: 32))
        }
    }
}
