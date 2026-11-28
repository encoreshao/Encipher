import Foundation
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#else
import AppKit
#endif

@MainActor
enum Clipboard {
    static let clearAfter: Duration = .seconds(30)

    /// Change count right after our last copy, so we only ever clear what we put there.
    private static var copiedChangeCount: Int?
    private static var quitObserver: NSObjectProtocol?

    /// iOS: kept off Universal Clipboard and expired by the OS even if the app is suspended.
    /// macOS: marked concealed/transient for clipboard managers, then cleared unless the user
    /// has copied something else since.
    static func copySecret(_ value: String) {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(30)]
        )
        copiedChangeCount = UIPasteboard.general.changeCount
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let changeCount = pasteboard.changeCount
        copiedChangeCount = changeCount
        Task { @MainActor in
            try? await Task.sleep(for: clearAfter)
            if pasteboard.changeCount == changeCount {
                clearIfOurs()
            }
        }
        #endif
    }

    /// Called on lock and quit so a copied secret doesn't outlive the unlocked session.
    static func clearIfOurs() {
        guard let copied = copiedChangeCount else { return }
        #if os(iOS)
        if UIPasteboard.general.changeCount == copied {
            UIPasteboard.general.items = []
        }
        #else
        if NSPasteboard.general.changeCount == copied {
            NSPasteboard.general.clearContents()
        }
        #endif
        copiedChangeCount = nil
    }

    static func clearOnQuit() {
        #if os(macOS)
        guard quitObserver == nil else { return }
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { clearIfOurs() }
        }
        #endif
    }
}
