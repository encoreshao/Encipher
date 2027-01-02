import EncipherBridge
import SwiftUI

#if os(iOS)
/// Push notifications from CloudKit arrive here; SwiftUI has no scene-level hook for them.
final class AppDelegate: NSObject, UIApplicationDelegate {
    var onRemoteNotification: (@MainActor () async -> Void)?

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        await onRemoteNotification?()
        return .newData
    }
}
#endif

@main
struct EncipherApp: App {
    @State private var model = AppModel()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        // Saved window and sidebar sizes from earlier runs would otherwise leak between UI tests.
        if VaultEnvironment.isUITesting, let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        #endif
        #if os(macOS)
        let model = AppModel()
        _model = State(initialValue: model)
        // Started here, not in a view's task, so a hidden launch by the browser helper still listens.
        BrowserBridgeServer.startIfNeeded(model: model)
        #endif
    }
    #if os(macOS)
    @AppStorage(SettingsView.showMenuBarExtraKey) private var showsMenuBarExtra = true
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    #if os(iOS)
                    appDelegate.onRemoteNotification = { [model] in await model.backgroundRefresh() }
                    #endif
                    await model.start()
                }
                #if os(macOS)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in
                    switch BrowserLink(url) {
                    case .connect: BrowserSetup.connectChrome()
                    case .item(let id):
                        NSApp.unhide(nil)
                        NSApp.activate()
                        model.pendingItemID = id
                    case nil: break
                    }
                }
                #endif
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) { CheckForUpdatesButton(model: model) }
        }
        #endif
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(phase)
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(AppModel.backgroundRefreshTaskID)) { [model] in
            await model.backgroundRefresh()
            await model.scheduleBackgroundRefresh()
        }
        #endif

        #if os(macOS)
        MenuBarExtra("Encipher", systemImage: "key.horizontal.fill", isInserted: $showsMenuBarExtra) {
            QuickAccessView()
                .environment(model)
                .preferredColorScheme(AppAppearance(rawValue: UserDefaults.standard.string(forKey: AppAppearance.storageKey) ?? "")?.colorScheme)
                .task { await model.start() }
        }
        .menuBarExtraStyle(.window)

        Settings {
            MacSettingsView()
                .environment(model)
        }
        #endif
    }
}
