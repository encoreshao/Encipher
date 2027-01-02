import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct AppReleaseTests {
    private func latest(_ body: String, status: Int = 200) async throws -> AppRelease? {
        try await AppRelease.latest(bundleID: "com.ekohe.encipher", isMac: true) { request in
            #expect(request.url?.absoluteString == "https://itunes.apple.com/lookup?bundleId=com.ekohe.encipher&entity=macSoftware")
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test(arguments: [("0.2.0", "0.1.0", true), ("0.10.0", "0.9.0", true), ("1.0", "1.0.0", false), ("1.0.1", "1.0", true), ("0.1.0", "0.2.0", false)])
    func versionsCompareByNumber(new: String, old: String, isNewer: Bool) {
        #expect(AppRelease(version: new, appID: 1).isNewer(than: old) == isNewer)
    }

    @Test func readsTheAppStoreListing() async throws {
        let release = try await latest(#"{"resultCount":1,"results":[{"version":"1.2.0","trackId":123,"kind":"mac-software"}]}"#)
        #expect(release?.version == "1.2.0")
        #expect(release?.page.absoluteString == "https://apps.apple.com/app/id123")
        #expect(try await latest(#"{"resultCount":0,"results":[]}"#) == nil)
    }

    @Test(arguments: [("<html>Sign in to Wi-Fi</html>", 200), (#"{"resultCount":0,"results":[]}"#, 503)])
    func anythingUnexpectedIsAnErrorNotUpToDate(body: String, status: Int) async {
        await #expect(throws: UpdateCheckError.unexpectedResponse) { try await latest(body, status: status) }
    }
}
