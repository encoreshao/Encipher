import Foundation
import Testing

@testable import EncipherBridge

struct BrowserLinkTests {
    @Test func mapsConnectChrome() {
        #expect(BrowserLink(URL(string: "encipher://connect/chrome")!) == .connect(browser: "chrome"))
    }

    @Test func ignoresEverythingElse() {
        for url in ["encipher://connect/firefox", "encipher://item/x", "https://connect/chrome", "encipher://connect"] {
            #expect(BrowserLink(URL(string: url)!) == nil)
        }
    }
}
