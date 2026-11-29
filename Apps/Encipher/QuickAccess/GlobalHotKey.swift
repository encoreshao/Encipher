#if os(macOS)
import Carbon.HIToolbox
import Foundation

/// Preset global shortcuts. Presets rather than a recorder: each is checked not to clash with
/// common system or browser shortcuts (⌘⇧L, for example, is Safari's sidebar).
enum QuickAccessShortcut: String, CaseIterable, Identifiable {
    case optionCommandBackslash
    case controlOptionSpace
    case shiftOptionCommandP
    case off

    static let defaultsKey = "quickAccessShortcut"
    static let `default` = QuickAccessShortcut.optionCommandBackslash

    var id: Self { self }

    var label: String {
        switch self {
        case .optionCommandBackslash: "⌥⌘\\"
        case .controlOptionSpace: "⌃⌥Space"
        case .shiftOptionCommandP: "⇧⌥⌘P"
        case .off: String(localized: "Off")
        }
    }

    var keyCombination: (keyCode: UInt32, modifiers: UInt32)? {
        switch self {
        case .optionCommandBackslash: (UInt32(kVK_ANSI_Backslash), UInt32(optionKey | cmdKey))
        case .controlOptionSpace: (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        case .shiftOptionCommandP: (UInt32(kVK_ANSI_P), UInt32(shiftKey | optionKey | cmdKey))
        case .off: nil
        }
    }
}

/// A system-wide hotkey via Carbon's RegisterEventHotKey: works in the App Store sandbox and
/// needs no accessibility permission. Call `unregister()` before dropping it.
@MainActor
final class GlobalHotKey {
    private let action: @MainActor () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// nil if the combination is already taken by another app.
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping @MainActor () -> Void) {
        self.action = action
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                // Carbon delivers hot key events on the main thread.
                MainActor.assumeIsolated { hotKey.action() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x454E_4350), id: 1) // "ENCP"
        let registered = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard installed == noErr, registered == noErr else {
            unregister()
            return nil
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}
#endif
