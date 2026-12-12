import Foundation

/// `encipher://connect/chrome` asks the app to set up Chrome.
public enum BrowserLink: Equatable, Sendable {
    case connect(browser: String)

    public init?(_ url: URL) {
        guard url.scheme == "encipher", url.host() == "connect" else { return nil }
        let browser = url.pathComponents.dropFirst().first
        guard browser == "chrome" else { return nil }
        self = .connect(browser: "chrome")
    }
}
