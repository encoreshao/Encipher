import Foundation
import Testing
@testable import EncipherBridge

@Suite struct NativeHostTests {
    @Test func chromeManifestAllowsOnlyOurExtension() throws {
        let data = try NativeHost.chromeManifest(helperPath: "/Applications/Encipher.app/Contents/Helpers/EncipherBrowserHelper", extensionID: "abc")
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["name"] as? String == "com.ekohe.encipher")
        #expect(json["type"] as? String == "stdio")
        #expect(json["path"] as? String == "/Applications/Encipher.app/Contents/Helpers/EncipherBrowserHelper")
        #expect(json["allowed_origins"] as? [String] == ["chrome-extension://abc/"])
    }

    @Test func extensionIDLooksLikeChromes() {
        #expect(NativeHost.chromeExtensionID.count == 32 && NativeHost.chromeExtensionID.allSatisfy { ("a"..."p").contains($0) })
    }
}
