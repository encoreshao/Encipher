import EncipherModels
import Foundation
import Testing
@testable import EncipherAutoFillCore

private let psl = PublicSuffixList.bundled!
private let matcher = DomainMatcher(suffixList: psl)

@Suite struct PublicSuffixListTests {
    @Test(arguments: [
        ("accounts.google.com", "google.com"),
        ("www.bbc.co.uk", "bbc.co.uk"),
        ("alice.github.io", "alice.github.io"),
        ("deep.alice.github.io", "alice.github.io"),
        ("foo.bar.ck", "foo.bar.ck"),       // *.ck wildcard
        ("www.ck", "www.ck"),               // !www.ck exception
        ("EXAMPLE.com.", "example.com"),
        ("foo.notarealtld", "foo.notarealtld"), // default "*" rule
        ("192.168.1.1", "192.168.1.1"),
    ])
    func registrableDomain(host: String, expected: String) {
        #expect(psl.registrableDomain(for: host) == expected)
    }

    @Test(arguments: ["co.uk", "github.io", "com", "bar.ck", ""])
    func publicSuffixesHaveNoRegistrableDomain(host: String) {
        #expect(psl.registrableDomain(for: host) == nil)
    }
}

@Suite struct DomainMatcherTests {
    @Test func domainModeMatchesSubdomainsOfTheSameSite() {
        #expect(matcher.matches(stored: "google.com", candidate: "https://accounts.google.com/signin"))
        #expect(matcher.matches(stored: "https://www.bbc.co.uk", candidate: "account.bbc.co.uk"))
        #expect(matcher.matches(stored: "example.com", candidate: "http://example.com"))
    }

    @Test func httpsLoginsAreNeverOfferedOnPlainHTTP() {
        for mode in [URLMatchMode.domain, .host, .startsWith] {
            #expect(!matcher.matches(stored: "https://example.com", candidate: "http://example.com", mode: mode))
        }
    }

    @Test func domainModeRefusesLookalikesAndOtherTenants() {
        #expect(!matcher.matches(stored: "alice.github.io", candidate: "bob.github.io"))
        #expect(!matcher.matches(stored: "example.com", candidate: "example.com.evil.net"))
        #expect(!matcher.matches(stored: "example.com", candidate: "evil-example.com"))
        #expect(!matcher.matches(stored: "bbc.co.uk", candidate: "other.co.uk"))
        #expect(!matcher.matches(stored: "", candidate: "example.com"))
    }

    @Test func hostModeRequiresSameHostAndPort() {
        #expect(matcher.matches(stored: "https://x.example.com", candidate: "x.example.com:443", mode: .host))
        #expect(!matcher.matches(stored: "https://example.com", candidate: "www.example.com", mode: .host))
        #expect(!matcher.matches(stored: "https://example.com:8443", candidate: "https://example.com", mode: .host))
    }

    @Test func startsWithAndNeverModes() {
        #expect(matcher.matches(stored: "https://example.com/admin", candidate: "https://example.com/admin/login", mode: .startsWith))
        #expect(!matcher.matches(stored: "https://example.com/admin", candidate: "https://example.com/shop", mode: .startsWith))
        #expect(!matcher.matches(stored: "https://example.com/admin", candidate: "https://example.com/administrator", mode: .startsWith))
        #expect(matcher.matches(stored: "https://bank.com", candidate: "https://bank.com/login", mode: .startsWith))
        #expect(!matcher.matches(stored: "https://bank.com", candidate: "https://bank.com.evil.com/login", mode: .startsWith))
        #expect(!matcher.matches(stored: "https://bank.com", candidate: "https://bank.com:8443/", mode: .startsWith))
        #expect(!matcher.matches(stored: "example.com", candidate: "example.com", mode: .never))
    }

    @Test func filtersLoginsUsingEachURLsMode() {
        let google = VaultItem(title: "Google", content: .login(Login(username: "a", password: "p", urls: ["google.com"])))
        let strict = VaultItem(title: "Strict", content: .login(Login(username: "b", password: "p",
            urls: [LoginURL("https://admin.google.com", matchMode: .host)])))
        let note = VaultItem(title: "Note", content: .secureNote)

        let matches = matcher.logins(in: [google, strict, note], matching: "https://accounts.google.com")
        #expect(matches.map(\.title) == ["Google"])
    }
}
