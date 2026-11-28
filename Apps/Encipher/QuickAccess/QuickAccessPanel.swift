#if os(macOS)
import AppKit
import SwiftUI

/// Spotlight-style floating panel opened by the global shortcut. Closes after a copy and hands
/// focus back to the app the user was in.
@MainActor
final class QuickAccessPanel {
    private let model: AppModel
    private var panel: NSPanel?
    private var hotKey: GlobalHotKey?

    init(model: AppModel) {
        self.model = model
    }

    /// Returns false if the shortcut is already used by another app.
    @discardableResult
    func register(_ shortcut: QuickAccessShortcut) -> Bool {
        hotKey?.unregister()
        hotKey = nil
        guard let combination = shortcut.keyCombination else { return true }
        hotKey = GlobalHotKey(keyCode: combination.keyCode, modifiers: combination.modifiers) { [weak self] in
            self?.toggle()
        }
        return hotKey != nil
    }

    func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        let otherWindowsVisible = NSApp.windows.contains { $0 !== panel && $0.isVisible && !($0 is NSPanel) }
        if !otherWindowsVisible {
            NSApp.hide(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 400),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(
            rootView: QuickAccessView(onCopy: { [weak self] in self?.close() })
                .environment(model)
        )
        return panel
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
#endif
