import Foundation

public enum NativeHost {
    public static let name = "com.ekohe.encipher"
    /// Derived from the public key in Web/apps/extension/manifest-key.txt.
    public static let chromeExtensionID = "kfmjfhhdbkkpdglebbpiadjibdpjgcgi"

    public static func chromeManifest(helperPath: String, extensionID: String) throws -> Data {
        let manifest: [String: Any] = [
            "name": name,
            "description": "Encipher",
            "path": helperPath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ]
        return try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
