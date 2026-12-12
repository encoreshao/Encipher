import Foundation

/// `encipher://connect/chrome` asks the app to set up Chrome; `encipher://item/<id>` opens an item.
public enum BrowserLink: Equatable, Sendable {
    case connect(browser: String)
    case item(UUID)

    public init?(_ url: URL) {
        guard url.scheme == "encipher" else { return nil }
        let argument = url.pathComponents.dropFirst().first
        switch url.host() {
        case "connect" where argument == "chrome":
            self = .connect(browser: "chrome")
        case "item":
            guard let argument, let id = UUID(uuidString: argument) else { return nil }
            self = .item(id)
        default:
            return nil
        }
    }
}
