import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// System events that should lock the vault immediately. Lives for the app's lifetime.
@MainActor
final class LockTriggers {
    private var observers: [NSObjectProtocol] = []

    init(onLock: @escaping @MainActor () -> Void) {
        #if os(iOS)
        observe(.default, UIApplication.protectedDataWillBecomeUnavailableNotification, onLock)
        #else
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification, onLock)
        observe(workspace, NSWorkspace.willSleepNotification, onLock)
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, onLock)
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), onLock)
        #endif
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ onLock: @escaping @MainActor () -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onLock() }
        })
    }
}
