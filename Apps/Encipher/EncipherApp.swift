import SwiftUI

@main
struct EncipherApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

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
        Settings {
            SettingsView()
                .environment(model)
                .frame(width: 440)
        }
        #endif
    }
}
