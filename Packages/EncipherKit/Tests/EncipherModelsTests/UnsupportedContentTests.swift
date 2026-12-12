import CryptoKit
import Foundation
import Testing
@testable import EncipherModels

@Suite struct UnsupportedContentTests {
    let vaultID = UUID()
    let key = SymmetricKey(size: .bits256)

    static let futureItem = #"""
    {"id":"6F2C3E2A-8C1B-4B7A-9E0D-1A2B3C4D5E6F","title":"Router","tags":["home"],
     "content":{"wifi":{"ssid":"Home","password":"secret","hidden":false,"channels":[1,6,11],"extra":null}}}
    """#

    private func decodeFutureItem() throws -> VaultItem {
        try ItemCodec.jsonDecoder().decode(VaultItem.self, from: Data(Self.futureItem.utf8))
    }

    @Test func unknownContentTypeDecodesAsUnsupported() throws {
        let item = try decodeFutureItem()
        guard case .unsupported(let content) = item.content else {
            Issue.record("Expected unsupported content, got \(item.content)")
            return
        }
        #expect(content.type == "wifi")
        #expect(content.value == .object([
            "ssid": .string("Home"),
            "password": .string("secret"),
            "hidden": .bool(false),
            "channels": .array([.number(1), .number(6), .number(11)]),
            "extra": .null,
        ]))
        #expect(item.tags == ["home"])
    }

    @Test func unsupportedContentSurvivesEditsAndAnEncryptionRoundTrip() throws {
        var item = try decodeFutureItem()
        let original = item.content
        item.title = "Office router"
        item.isFavorite = true
        item.folder = "Network"
        let record = try ItemCodec.seal(item, vaultID: vaultID, keyVersion: 1, vaultKey: key)
        let reopened = try ItemCodec.open(record, vaultKey: key)
        #expect(reopened.content == original)
        #expect(reopened.title == "Office router")
        #expect(reopened.folder == "Network")
    }

    @Test func knownTypesKeepTheirStoredFormat() throws {
        let login = VaultItem(title: "x", content: .login(Login(username: "a", password: "b")))
        let loginJSON = String(decoding: try ItemCodec.jsonEncoder().encode(login), as: UTF8.self)
        #expect(loginJSON.contains(#""content":{"login":{"_0":{"#))

        let note = VaultItem(title: "n", content: .secureNote)
        let noteJSON = String(decoding: try ItemCodec.jsonEncoder().encode(note), as: UTF8.self)
        #expect(noteJSON.contains(#""content":{"secureNote":{}}"#))
    }

    @Test func storedLoginFromAnOlderVersionStillDecodes() throws {
        let json = #"{"id":"6F2C3E2A-8C1B-4B7A-9E0D-1A2B3C4D5E6F","title":"Old","content":{"login":{"_0":{"username":"a","password":"b","urls":[]}}}}"#
        let item = try ItemCodec.jsonDecoder().decode(VaultItem.self, from: Data(json.utf8))
        #expect(item.content == .login(Login(username: "a", password: "b")))
    }
}
