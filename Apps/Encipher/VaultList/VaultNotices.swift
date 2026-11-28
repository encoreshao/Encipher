import SwiftUI

/// Shown when a different vault arrived from iCloud, typically because this device created its
/// own while offline. Combining keeps every device on one vault.
struct OtherVaultNotice: View {
    @Environment(AppModel.self) private var model
    @State private var isCombining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Another Encipher vault was found in iCloud", systemImage: "square.stack.3d.up")
                .font(.headline)
            Text("Your other devices probably use it. Combine to move this device's items into it, so all your devices share one vault.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Combine Vaults…") { isCombining = true }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $isCombining) {
            NavigationStack {
                ConfirmWithPasswordView(
                    title: "Combine Vaults",
                    explanation: "Enter the master password of the vault from iCloud. This device's items will be moved into it and this device's separate vault removed, here and in iCloud.",
                    actionLabel: "Combine"
                ) { await model.combineIntoOtherVault(password: $0) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { isCombining = false }
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 420, minHeight: 280)
            #endif
        }
    }
}
