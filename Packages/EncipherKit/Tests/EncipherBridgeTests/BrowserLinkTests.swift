import Foundation
import Testing

@testable import EncipherBridge

struct BrowserLinkTests {
    @Test func mapsConnectChrome() {
        #expect(BrowserLink(URL(string: "encipher://connect/chrome")!) == .connect(browser: "chrome"))
    }

    @Test func mapsItemWithAnyCaseUUID() {
        let id = UUID()
        #expect(BrowserLink(URL(string: "encipher://item/\(id.uuidString)")!) == .item(id))
        #expect(BrowserLink(URL(string: "encipher://item/\(id.uuidString.lowercased())")!) == .item(id))
    }

    @Test func ignoresEverythingElse() {
        for url in ["encipher://connect/firefox", "encipher://item/", "encipher://item/not-a-uuid", "https://connect/chrome", "encipher://connect"] {
            #expect(BrowserLink(URL(string: url)!) == nil)
        }
    }
}
