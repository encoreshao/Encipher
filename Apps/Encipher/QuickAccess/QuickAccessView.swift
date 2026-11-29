#if os(macOS)
import EncipherModels
import EncipherUtilities
import SwiftUI

/// Compact search-and-copy view used by the menu bar window and the shortcut panel.
struct QuickAccessView: View {
    /// Called after something was copied (the shortcut panel closes itself).
    var onCopy: (() -> Void)?

    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [VaultItem] = []
    @State private var selection: VaultItem.ID?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        Group {
            switch model.phase {
            case .unlocked:
                unlocked
            case .locked:
                UnlockView(
                    notice: model.biometricStatus.passwordNotice,
                    biometric: model.biometricOption,
                    unlockWithPassword: { await model.unlock(password: $0) },
                    unlockWithRecoveryKey: { await model.unlock(recoveryKey: $0) }
                )
            default:
                ContentUnavailableView(
                    "No Vault Yet",
                    systemImage: "key",
                    description: Text("Open Encipher to set up your vault.")
                )
            }
        }
        .frame(width: 440, height: 400)
    }

    private var unlocked: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search logins", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFocused)
                    .onSubmit(copySelectedPassword)
            }
            .padding(12)
            Divider()

            if results.isEmpty {
                ContentUnavailableView(query.isEmpty ? LocalizedStringKey("No Logins") : LocalizedStringKey("No Results"), systemImage: "key")
                    .frame(maxHeight: .infinity)
            } else {
                List(results, selection: $selection) { item in
                    QuickAccessRow(item: item, onCopy: copied)
                        .tag(item.id)
                }
                .listStyle(.plain)
            }

            Divider()
            HStack {
                Text("↩ copies the password")
                Spacer()
                Button("Lock") { Task { await model.lock() } }
                    .buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .task(id: query) {
            results = await model.quickSearch(query)
            selection = results.first?.id
        }
        .onAppear { isSearchFocused = true }
    }

    private func copySelectedPassword() {
        guard let item = results.first(where: { $0.id == selection }) ?? results.first,
              case .login(let login) = item.content
        else { return }
        Clipboard.copySecret(login.password)
        copied()
    }

    private func copied() {
        model.recordActivity()
        onCopy?()
    }
}

private struct QuickAccessRow: View {
    let item: VaultItem
    let onCopy: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.title).lineLimit(1)
                if let login, !login.username.isEmpty {
                    Text(login.username)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if let login {
                if !login.username.isEmpty {
                    copyButton("Copy username", systemImage: "person", value: login.username)
                }
                copyButton("Copy password", systemImage: "key", value: login.password)
                if let totp = login.totp {
                    Button {
                        if let code = try? TOTP.code(for: totp, at: .now) {
                            Clipboard.copySecret(code)
                            onCopy()
                        }
                    } label: {
                        Image(systemName: "clock")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy one-time code")
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var login: Login? {
        if case .login(let login) = item.content { login } else { nil }
    }

    private func copyButton(_ help: LocalizedStringKey, systemImage: String, value: String) -> some View {
        Button {
            Clipboard.copySecret(value)
            onCopy()
        } label: {
            Image(systemName: systemImage)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
#endif
