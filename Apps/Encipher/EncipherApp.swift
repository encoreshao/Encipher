import SwiftUI

@main
struct EncipherApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @AppStorage(SettingsView.showMenuBarExtraKey) private var showsMenuBarExtra = true
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(phase)
        }

        #if os(macOS)
        MenuBarExtra("Encipher", systemImage: "key.horizontal.fill", isInserted: $showsMenuBarExtra) {
            QuickAccessView()
                .environment(model)
                .task { await model.start() }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
                .frame(width: 440)
        }
        #endif
    }
}
