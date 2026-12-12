import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct PasswordExporterTests {
    static let secret = Data("12345678901234567890".utf8)

    @Test func loginsAndNotesRoundTripThroughTheImporter() throws {
        let trickyNotes = "line one, with \"quotes\"\nline two"
        let items = [
            VaultItem(
                title: "GitHub",
                content: .login(Login(
                    username: "octocat", password: "=hunter2,\"x\"",
                    urls: ["https://github.com", "https://gist.github.com"], totp: TOTPConfig(secret: Self.secret)
                )),
                folder: "Dev", isFavorite: true, notes: trickyNotes
            ),
            VaultItem(
                title: "Bank",
                content: .login(Login(username: "alice", password: "pw",
                                      totp: TOTPConfig(secret: Self.secret, algorithm: .sha256, digits: 8, period: 60)))
            ),
            VaultItem(title: "Wi-Fi", content: .secureNote, notes: "SSID: home"),
        ]

        let imported = try PasswordImporter.importCSV(Data(PasswordExporter.csv(items).utf8))

        #expect(imported.source == .bitwarden)
        #expect(imported.skipped.isEmpty)
        #expect(imported.items.map(\.title) == ["GitHub", "Bank", "Wi-Fi"])

        let github = imported.items[0]
        guard case .login(let login) = github.content else { Issue.record("GitHub isn't a login"); return }
        #expect(login.username == "octocat")
        #expect(login.password == "=hunter2,\"x\"")
        #expect(login.urls.map(\.value) == ["https://github.com", "https://gist.github.com"])
        #expect(login.totp == TOTPConfig(secret: Self.secret))
        #expect(github.folder == "Dev")
        #expect(github.isFavorite)
        #expect(github.notes == trickyNotes)

        guard case .login(let bank) = imported.items[1].content else { Issue.record("Bank isn't a login"); return }
        #expect(bank.totp == TOTPConfig(secret: Self.secret, algorithm: .sha256, digits: 8, period: 60))

        #expect(imported.items[2].content == .secureNote)
        #expect(imported.items[2].notes == "SSID: home")
    }

    @Test func cardsIdentitiesAndPasskeysAreLeftOut() {
        let items = [
            VaultItem(title: "Visa", content: .card(Card(cardholderName: "Alice", number: "4111111111111111"))),
            VaultItem(title: "Me", content: .identity(Identity(fullName: "Alice"))),
            VaultItem(title: "Key", content: .passkey(PasskeyRecord(
                relyingPartyID: "example.com", credentialID: Data([1]), userHandle: Data([2]),
                username: "alice", privateKey: Data(repeating: 7, count: 32)
            ))),
        ]
        #expect(PasswordExporter.csv(items) == PasswordExporter.header.joined(separator: ",") + "\n")
    }

    @Test func customFieldsGoInTheFieldsColumn() {
        let item = VaultItem(title: "Router", content: .secureNote, customFields: [
            CustomField(label: "PIN", value: "1234"),
            CustomField(label: "Admin", value: "root"),
        ])
        let rows = CSVParser.parse(PasswordExporter.csv([item]))
        #expect(rows.count == 2)
        #expect(rows[1][PasswordExporter.header.firstIndex(of: "fields")!] == "PIN: 1234\nAdmin: root")
    }
}
