#if os(macOS)
import AppKit

/// Cancel is the default button: Return must never approve a pairing or a mismatched fill.
@MainActor
enum BrowserBridgeDialogs {
    static func approvePairing(browser: String, code: [String]) -> Bool {
        ask(
            title: String(localized: "Connect \(browser) to Encipher?"),
            message: String(localized: "Connect only if \(browser) shows the same four words:\n\n\(code.joined(separator: "  "))\n\nTo see them, look at the Encipher tab or popup in \(browser)."),
            confirm: String(localized: "Connect")
        )
    }

    static func confirmFill(title: String, savedFor: String, on origin: String) -> Bool {
        ask(
            title: String(localized: "Fill “\(title)” on \(host(origin))?"),
            message: String(localized: "This login is saved for \(host(savedFor)). Phishing sites copy the look of real ones; fill only if you trust this site."),
            confirm: String(localized: "Fill Anyway")
        )
    }

    private static func ask(title: String, message: String, confirm: String) -> Bool {
        NSApp.unhide(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: confirm)
        alert.window.level = .modalPanel
        alert.window.orderFrontRegardless()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func host(_ url: String) -> String {
        URL(string: url.contains("://") ? url : "https://\(url)")?.host() ?? url
    }
}
#endif
