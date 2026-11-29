import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

private func importing(_ csv: String) throws -> PasswordImport {
    try PasswordImporter.importCSV(Data(csv.utf8), now: Date(timeIntervalSince1970: 1_800_000_000))
}

private func login(_ item: VaultItem) -> Login? {
    if case .login(let login) = item.content { login } else { nil }
}

@Suite struct CSVParserTests {
    @Test func handlesQuotesCommasNewlinesAndLineEndings() {
        let csv = "\u{FEFF}a,b,c\r\n\"x, y\",\"say \"\"hi\"\"\",\"line1\nline2\"\r\n\nlast,,\n"
        #expect(CSVParser.parse(csv) == [
            ["a", "b", "c"],
            ["x, y", "say \"hi\"", "line1\nline2"],
            ["last", "", ""],
        ])
    }

    @Test func handlesMissingTrailingNewlineAndCROnly() {
        #expect(CSVParser.parse("a,b\rc,d") == [["a", "b"], ["c", "d"]])
    }
}

@Suite struct PasswordImporterTests {
    @Test func chrome() throws {
        let result = try importing("""
        name,url,username,password,note
        GitHub,https://github.com/login,alice,gh-pass,work account
        """)
        #expect(result.source == .chrome)
        let item = try #require(result.items.first)
        #expect(item.title == "GitHub")
        #expect(login(item)?.password == "gh-pass")
        #expect(login(item)?.urls == ["https://github.com/login"])
        #expect(item.notes == "work account")
    }

    @Test func applePasswordsWithOneTimeCode() throws {
        let result = try importing("""
        Title,URL,Username,Password,Notes,OTPAuth
        Example,https://example.com,bob,pw,,otpauth://totp/Example:bob?secret=JBSWY3DPEHPK3PXP&digits=8
        """)
        #expect(result.source == .applePasswords)
        let item = try #require(result.items.first)
        let totp = try #require(login(item)?.totp)
        #expect(totp.digits == 8)
        #expect(totp.secret == Base32.decode("JBSWY3DPEHPK3PXP"))
    }

    @Test func firefoxDerivesTitleFromWebsite() throws {
        let result = try importing("""
        "url","username","password","httpRealm","formActionOrigin","guid","timeCreated","timeLastUsed","timePasswordChanged"
        "https://accounts.example.org","carol","ff-pass",,"https://accounts.example.org","{1}","1","2","3"
        """)
        #expect(result.source == .firefox)
        #expect(result.items.first?.title == "accounts.example.org")
    }

    @Test func bitwardenLoginsNotesFavoritesFoldersAndMultipleURLs() throws {
        let result = try importing("""
        folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp
        Work,1,login,Mail,,,0,"https://mail.example.com,https://example.com",dave,bw-pass,JBSWY3DPEHPK3PXP
        ,,note,Wi-Fi,"SSID: home
        Key: secret",,0,,,,
        """)
        #expect(result.source == .bitwarden)
        #expect(result.items.count == 2)

        let mail = result.items[0]
        #expect(mail.isFavorite)
        #expect(mail.folder == "Work")
        #expect(mail.tags.isEmpty)
        #expect(login(mail)?.urls == ["https://mail.example.com", "https://example.com"])
        #expect(login(mail)?.totp?.secret == Base32.decode("JBSWY3DPEHPK3PXP"))

        let wifi = result.items[1]
        #expect(wifi.content == .secureNote)
        #expect(wifi.notes == "SSID: home\nKey: secret")
    }

    @Test func onePasswordTagsAndArchived() throws {
        let result = try importing("""
        Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes
        Bank,https://bank.example,erin,1p-pass,,false,true,"finance,important",
        """)
        #expect(result.source == .onePassword)
        let item = try #require(result.items.first)
        #expect(!item.isFavorite)
        #expect(item.tags == ["finance", "important", "Archived"])
    }

    @Test func unreadableOneTimeCodeIsKeptAsHiddenField() throws {
        let result = try importing("""
        name,url,username,password,totp
        Game,https://game.example,frank,pw,steam://ABCDEF
        """)
        let item = try #require(result.items.first)
        #expect(login(item)?.totp == nil)
        #expect(item.customFields == [CustomField(label: "One-time code setup", value: "steam://ABCDEF", isConcealed: true)])
    }

    @Test func emptyRowsAreReportedNotImported() throws {
        let result = try importing("""
        name,url,username,password
        Good,https://good.example,g,pw
        Nothing,,,
        """)
        #expect(result.items.map(\.title) == ["Good"])
        #expect(result.skipped == [.init(row: 3, reason: "No title, website, username, password or note.")])
    }

    @Test func rejectsFilesWithoutUsableColumns() {
        #expect(throws: PasswordImportError.unrecognizedColumns(["first", "last"])) {
            try importing("first,last\nA,B\n")
        }
        #expect(throws: PasswordImportError.empty) { try importing("") }
        #expect(throws: PasswordImportError.tooLarge) {
            try PasswordImporter.importCSV(Data(count: PasswordImporter.maximumFileSize + 1))
        }
        #expect(throws: PasswordImportError.notText) {
            try PasswordImporter.importCSV(Data([0xFF, 0xFE, 0xFD]))
        }
    }
}
