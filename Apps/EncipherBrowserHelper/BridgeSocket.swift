import Foundation

enum BridgeSocket {
    /// Signed builds meet in the App Group container; unsigned ones aren't sandboxed and use the debug folder.
    static func url(appIdentifierPrefix: String?) -> URL? {
        let url: URL?
        if let appIdentifierPrefix {
            url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appIdentifierPrefix + "com.ekohe.encipher")?
                .appending(path: "browser.sock")
        } else {
            url = URL.applicationSupportDirectory.appending(path: "Encipher-Debug/browser.sock")
        }
        guard let url, url.path.utf8.count < 104 else { return nil }
        return url
    }
}
