import Foundation
#if os(iOS)
import UIKit
import UniformTypeIdentifiers
#else
import AppKit
#endif

enum Clipboard {
    static let clearAfter: Duration = .seconds(30)

    /// iOS: kept off Universal Clipboard and expired by the OS even if the app is suspended.
    /// macOS: marked concealed/transient for clipboard managers, then cleared unless the user
    /// has copied something else since.
    @MainActor
    static func copySecret(_ value: String) {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(30)]
        )
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let changeCount = pasteboard.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: clearAfter)
            if pasteboard.changeCount == changeCount {
                pasteboard.clearContents()
            }
        }
        #endif
    }
}
