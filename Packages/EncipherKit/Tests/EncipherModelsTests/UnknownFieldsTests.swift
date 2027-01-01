import CryptoKit
import Foundation
import Testing
@testable import EncipherModels

@Suite struct UnknownFieldsTests {
    private let json = #"""
    {"id":"6F2C3E2A-8C1B-4B7A-9E0D-1A2B3C4D5E6F","title":"Bank","createdAt":1800000000123,"modifiedAt":1800000000456,
     "expiresAt":1900000000000,"attachments":[{"name":"a.pdf"}],
     "content":{"login":{"_0":{"username":"alice","password":"pw","urls":[],"pinHint":"cat"}}}}
    """#

    private func decoded() throws -> VaultItem {
        try ItemCodec.jsonDecoder().decode(VaultItem.self, from: Data(json.utf8))
    }

    private func object(_ item: VaultItem) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: ItemCodec.jsonEncoder().encode(item)) as? [String: Any])
    }

    @Test func fieldsFromANewerVersionSurviveAnEdit() throws {
        var item = try decoded()
        item.title = "My bank"
        item.content = .login(Login(username: "alice", password: "changed"))

        let key = SymmetricKey(size: .bits256)
        let reopened = try ItemCodec.open(ItemCodec.seal(item, vaultID: UUID(), keyVersion: 1, vaultKey: key), vaultKey: key)
        #expect(reopened == item)

        let stored = try object(reopened)
        #expect(stored["title"] as? String == "My bank")
        #expect(stored["createdAt"] as? Int64 == 1_800_000_000_123)
        #expect(stored["expiresAt"] as? Int64 == 1_900_000_000_000)
        #expect((stored["attachments"] as? [[String: String]]) == [["name": "a.pdf"]])
        let login = ((stored["content"] as? [String: Any])?["login"] as? [String: Any])?["_0"] as? [String: Any]
        #expect(login?["password"] as? String == "changed")
        #expect(login?["pinHint"] as? String == "cat")
    }

    @Test func fieldsOfAReplacedTypeAreDropped() throws {
        var item = try decoded()
        item.content = .secureNote
        let content = try object(item)["content"] as? [String: Any]
        #expect(content?.keys.sorted() == ["secureNote"])
    }

    @Test func itemsWithoutUnknownFieldsHaveNone() throws {
        let item = VaultItem(title: "Plain", content: .login(Login(username: "a", password: "b", urls: ["example.com"])), folder: "F")
        let copy = try ItemCodec.jsonDecoder().decode(VaultItem.self, from: ItemCodec.jsonEncoder().encode(item))
        #expect(copy.unknownFields.isEmpty)
    }
}
