import EncipherModels
import SwiftUI

struct AutoFillRootView: View {
    @Bindable var model: AutoFillModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .loading:
                    ProgressView()
                case .noVault:
                    ContentUnavailableView(
                        "No Vault Yet",
                        systemImage: "lock.slash",
                        description: Text("Open Encipher to create your vault first.")
                    )
                case .failed(let message):
                    ContentUnavailableView("Can't Open Vault", systemImage: "exclamationmark.triangle", description: Text(message))
                case .locked:
                    UnlockView(
                        title: "Unlock Encipher",
                        notice: model.biometricStatus.passwordNotice,
                        biometric: model.biometricOption,
                        unlockWithPassword: { await model.unlock(password: $0) },
                        unlockWithRecoveryKey: { await model.unlock(recoveryKey: $0) }
                    )
                case .choosingLogin:
                    CredentialListView(model: model)
                case .choosingPasskey:
                    PasskeyListView(model: model)
                case .confirmingPasskey(let request):
                    PasskeyRegistrationView(model: model, request: request)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.onCancel() }
                }
            }
        }
    }
}

private struct CredentialListView: View {
    @Bindable var model: AutoFillModel
    @State private var isCreatingLogin = false

    var body: some View {
        List {
            if model.canCreateLogin {
                Button {
                    isCreatingLogin = true
                } label: {
                    Label("New Login for \(model.siteName)", systemImage: "plus.circle")
                }
            }
            if !model.matches.isEmpty {
                Section("For \(model.siteName)") {
                    ForEach(model.matches) { row($0) }
                }
            }
            Section(model.matches.isEmpty ? LocalizedStringKey("All Logins") : LocalizedStringKey("Other Logins")) {
                ForEach(model.otherLogins) { row($0) }
            }
        }
        .searchable(text: $model.searchText)
        .navigationTitle("Choose a Login")
        .sheet(isPresented: $isCreatingLogin) {
            NewLoginView(model: model)
        }
    }

    private func row(_ item: VaultItem) -> some View {
        Button {
            model.select(item)
        } label: {
            VStack(alignment: .leading) {
                Text(item.title)
                if case .login(let login) = item.content, !login.username.isEmpty {
                    Text(login.username)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
