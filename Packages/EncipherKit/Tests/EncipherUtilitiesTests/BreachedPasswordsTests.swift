import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct BreachedPasswordsTests {
    // SHA-1("password") = 5BAA6 1E4C9B93F3F0682250B6CF8331B7EE68FD8
    private let match = "1E4C9B93F3F0682250B6CF8331B7EE68FD8"
    private let other = "0018A45C4D1DEF81644B54AB7F969B88D65"

    private func check(_ body: String, status: Int = 200, inspect: @escaping @Sendable (URLRequest) -> Void = { _ in }) async throws -> Bool {
        try await BreachedPasswords.isBreached("password") { request in
            inspect(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    @Test func onlyFiveCharactersOfTheHashAreSent() async throws {
        let found = try await check("\(other):3\r\n\(match):52256179") { request in
            #expect(request.url?.absoluteString == "https://api.pwnedpasswords.com/range/5BAA6")
            #expect(request.value(forHTTPHeaderField: "Add-Padding") == "true")
            #expect(request.httpBody == nil)
        }
        #expect(found)
    }

    @Test func otherPasswordsAndPaddingDoNotMatch() async throws {
        #expect(try await !check("\(other):3"))
        #expect(try await !check("\(match):0"))
    }

    @Test(arguments: [("", 200), ("<html>Sign in to Wi-Fi</html>", 200), ("busy", 503)])
    func anythingUnexpectedIsAnErrorNotAllClear(body: String, status: Int) async {
        await #expect(throws: BreachCheckError.unexpectedResponse) { try await check(body, status: status) }
    }

    @Test func resultsExpireAndForgetRemovedPasswords() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var results = BreachResults()
        #expect(results.needsCheck("password", now: now))
        results.record("password", isBreached: true, at: now)
        results.record("safe", isBreached: false, at: now)
        #expect(results.isBreached("password"))
        #expect(!results.isBreached("safe"))
        #expect(!results.needsCheck("password", now: now.addingTimeInterval(BreachResults.maxAge - 1)))
        #expect(results.needsCheck("password", now: now.addingTimeInterval(BreachResults.maxAge)))
        #expect(!String(decoding: try JSONEncoder().encode(results), as: UTF8.self).contains("password"))
        results.keepOnly(["safe"])
        #expect(!results.isBreached("password"))
    }

    @Test func breachedPasswordsShowUpInPasswordHealth() {
        var results = BreachResults()
        results.record("vK9#qLz2!mRt8@Wx", isBreached: true, at: .now)
        let item = VaultItem(title: "Login", content: .login(Login(username: "a", password: "vK9#qLz2!mRt8@Wx")))
        #expect(PasswordHealth(items: [item], breaches: results).findings[item.id] == [.breached])
    }
}
