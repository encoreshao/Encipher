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
    @State private var hovered: VaultItem.ID?
    @State private var confirmation: CopiedField?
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
                    compact: true,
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
        .frame(width: 440, height: 420)
        .background(Theme.card)
    }

    private var unlocked: some View {
        VStack(spacing: 0) {
            searchField
            Divider()
            resultList
            footer
        }
        .task(id: query) {
            results = await model.quickSearch(query)
            selection = results.first?.id
        }
        .onAppear { isSearchFocused = true }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)
            TextField("Search logins", text: $query)
                .textFieldStyle(.plain)
                .font(.title2)
                .focused($isSearchFocused)
                .onSubmit { copy(.password) }
                .onKeyPress(.downArrow) { moveSelection(by: 1) }
                .onKeyPress(.upArrow) { moveSelection(by: -1) }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    copy(.username)
                    return .handled
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help("Clear")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    @ViewBuilder
    private var resultList: some View {
        if results.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? LocalizedStringKey("No Logins") : LocalizedStringKey("No Results"),
                systemImage: query.isEmpty ? "key" : "magnifyingglass"
            )
            .frame(maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Text("Logins")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 4)
                        ForEach(results) { item in
                            QuickAccessRow(
                                item: item,
                                isSelected: item.id == selection,
                                showsActions: item.id == selection || item.id == hovered,
                                onCopy: { field, value in copy(field, value: value) }
                            )
                            .id(item.id)
                            .contentShape(.rect)
                            .onTapGesture { selection = item.id }
                            .onHover { inside in
                                if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                            }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selection) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let confirmation {
                Label(confirmation.message, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .transition(.opacity)
            } else {
                KeyHint(keys: "↩", title: "Copy password")
                KeyHint(keys: "⇧↩", title: "Copy username")
            }
            Spacer()
            Button {
                Task { await model.lock() }
            } label: {
                Label("Lock", systemImage: "lock")
            }
            .buttonStyle(.borderless)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .animation(.easeOut(duration: 0.15), value: confirmation)
    }

    private var selectedLogin: Login? {
        guard let item = results.first(where: { $0.id == selection }) ?? results.first,
              case .login(let login) = item.content
        else { return nil }
        return login
    }

    private func moveSelection(by offset: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        let current = results.firstIndex { $0.id == selection } ?? -offset
        let next = min(max(current + offset, 0), results.count - 1)
        selection = results[next].id
        return .handled
    }

    private func copy(_ field: CopiedField) {
        guard let login = selectedLogin else { return }
        let value = field == .username ? login.username : login.password
        guard !value.isEmpty else { return }
        copy(field, value: value)
    }

    private func copy(_ field: CopiedField, value: String) {
        Clipboard.copySecret(value)
        model.recordActivity()
        confirmation = field
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if confirmation == field { confirmation = nil }
        }
        onCopy?()
    }
}

enum CopiedField: Equatable {
    case username, password, code

    var message: LocalizedStringKey {
        switch self {
        case .username: "Username copied"
        case .password: "Password copied"
        case .code: "Code copied"
        }
    }
}

private struct KeyHint: View {
    let keys: String
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: .rect(cornerRadius: 4))
            Text(title)
        }
    }
}

private struct QuickAccessRow: View {
    let item: VaultItem
    let isSelected: Bool
    let showsActions: Bool
    let onCopy: (CopiedField, String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Monogram(title: item.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let login, !login.username.isEmpty {
                    Text(login.username)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let login, showsActions {
                HStack(spacing: 2) {
                    if !login.username.isEmpty {
                        ActionButton(help: "Copy username", systemImage: "person") {
                            onCopy(.username, login.username)
                        }
                    }
                    ActionButton(help: "Copy password", systemImage: "key") {
                        onCopy(.password, login.password)
                    }
                    if let totp = login.totp {
                        ActionButton(help: "Copy one-time code", systemImage: "clock") {
                            if let code = try? TOTP.code(for: totp, at: .now) {
                                onCopy(.code, code)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Theme.selection : .clear)
        }
    }

    private var login: Login? {
        if case .login(let login) = item.content { login } else { nil }
    }
}

private struct ActionButton: View {
    let help: LocalizedStringKey
    let systemImage: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(isHovered ? Theme.tile : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isHovered ? .primary : .secondary)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

/// A colored initial standing in for a site icon; the hue comes from the title so it stays stable.
private struct Monogram: View {
    let title: String

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(color.gradient)
            .frame(width: 30, height: 30)
            .overlay {
                Text(initial)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
    }

    private var initial: String {
        title.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "•"
    }

    private var color: Color {
        let seed = title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hue: Double(seed % 360) / 360, saturation: 0.55, brightness: 0.78)
    }
}
#endif
