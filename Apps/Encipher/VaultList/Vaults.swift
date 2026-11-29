import EncipherVault
import SwiftUI

typealias VaultSummary = VaultSession.VaultSummary

extension VaultSummary {
    var color: Color { ItemIcon.palette[colorIndex % ItemIcon.palette.count] }
}

/// A vault's square badge: its colour and initial, like a workspace icon in Slack.
struct VaultBadge: View {
    let name: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                Text(name.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

#if os(macOS)
/// The Slack-style column of vaults at the window's left edge. ⌘1–⌘9 switch between them.
struct VaultRail: View {
    @Environment(AppModel.self) private var model
    let onAddVault: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ForEach(Array(model.vaults.enumerated()), id: \.element.id) { index, vault in
                railButton(vault, index: index)
            }
            Button(action: onAddVault) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 40, height: 40)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
            }
            .buttonStyle(.plain)
            .help("New Vault")
            .accessibilityLabel("New Vault")

            Spacer()

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings (⌘,)")
            Button { Task { await model.lock() } } label: {
                Image(systemName: "lock")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .help("Lock Encipher (⇧⌘L)")
            .accessibilityLabel("Lock")
        }
        .padding(.top, 44)
        .padding(.bottom, 16)
        .frame(width: 72)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.05))
    }

    private func railButton(_ vault: VaultSummary, index: Int) -> some View {
        let isCurrent = vault.id == model.currentVault?.id
        return Button {
            Task { await model.switchVault(to: vault.id) }
        } label: {
            VStack(spacing: 4) {
                VaultBadge(name: vault.name, color: vault.color)
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(isCurrent ? Color.primary : .clear, lineWidth: 2)
                    }
                Text(vault.name)
                    .font(.system(size: 10, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 64)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(index < 9 ? "\(vault.name) (⌘\(index + 1))" : vault.name)
        .accessibilityLabel(vault.name)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .modifier(NumberShortcut(index: index))
    }
}

private struct NumberShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9 {
            content.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        } else {
            content
        }
    }
}
#endif

/// The current vault's name with a menu to switch vaults, add one or edit this one.
struct VaultSwitcher: View {
    @Environment(AppModel.self) private var model
    var font: Font = .largeTitle.bold()
    let onAddVault: () -> Void
    let onEditVault: (UUID) -> Void

    var body: some View {
        Menu {
            ForEach(model.vaults) { vault in
                Button {
                    Task { await model.switchVault(to: vault.id) }
                } label: {
                    if vault.id == model.currentVault?.id {
                        Label(vault.name, systemImage: "checkmark")
                    } else {
                        Text(vault.name)
                    }
                }
            }
            Divider()
            Button("New Vault…", systemImage: "plus", action: onAddVault)
            if let current = model.currentVault {
                Button("Edit “\(current.name)”…", systemImage: "pencil") { onEditVault(current.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.currentVault?.name ?? "Encipher")
                    .font(font)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .fixedSize()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Vault: \(model.currentVault?.name ?? "")")
        .accessibilityIdentifier("vault.switcher")
    }
}

/// Creates a vault, or renames, recolours or deletes one. A page, not a sheet.
struct VaultEditorView: View {
    @Environment(AppModel.self) private var model
    let vaultID: UUID?
    let onFinish: () -> Void

    @State private var name = ""
    @State private var colorIndex = 1
    @State private var error: String?
    @State private var isConfirmingDelete = false
    @State private var isWorking = false

    private var vault: VaultSummary? { vaultID.flatMap { id in model.vaults.first { $0.id == id } } }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    VaultBadge(name: trimmedName.isEmpty ? "?" : trimmedName, color: ItemIcon.palette[colorIndex % ItemIcon.palette.count], size: 52)
                    TextField("Name", text: $name, prompt: Text("Vault name, e.g. Work"))
                        .font(.title3.weight(.semibold))
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .onSubmit { Task { await save() } }
                        .accessibilityIdentifier("vault.name")
                }
                .padding(.vertical, 4)
            }
            Section("Color") {
                HStack(spacing: 10) {
                    ForEach(ItemIcon.palette.indices, id: \.self) { index in
                        Button {
                            colorIndex = index
                        } label: {
                            Circle()
                                .fill(ItemIcon.palette[index])
                                .frame(width: 26, height: 26)
                                .overlay {
                                    if index == colorIndex {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(index + 1)")
                        .accessibilityAddTraits(index == colorIndex ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
            } footer: {
                Text(vault?.isMain == true
                     ? "Your main vault opens with your master password, recovery key or Touch ID / Face ID."
                     : "Each vault has its own encryption key, kept inside your main vault, so unlocking Encipher opens every vault on all your devices.")
            }
            if let vault, !vault.isMain {
                Section {
                    Button("Delete Vault…", role: .destructive) { isConfirmingDelete = true }
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(vaultID == nil ? "New Vault" : "Edit Vault")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(vaultID == nil ? "Create" : "Save") { Task { await save() } }
                    .disabled(trimmedName.isEmpty || isWorking)
            }
        }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button("Cancel", action: onFinish)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text(vaultID == nil ? "New Vault" : "Edit Vault").font(.headline)
                Spacer()
                Button(vaultID == nil ? "Create" : "Save") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedName.isEmpty || isWorking)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
        #endif
        .confirmationDialog("Delete “\(vault?.name ?? "")” and everything in it?", isPresented: $isConfirmingDelete) {
            Button("Delete Vault", role: .destructive) {
                Task {
                    guard let vaultID else { return }
                    error = await model.removeVault(vaultID)
                    if error == nil { onFinish() }
                }
            }
        } message: {
            Text("Its \(vault?.itemCount ?? 0) item(s) will be removed from all your devices and from iCloud.")
        }
        .onAppear {
            if let vault {
                name = vault.name
                colorIndex = vault.colorIndex
            } else {
                colorIndex = model.vaults.count % ItemIcon.palette.count
            }
        }
    }

    private func save() async {
        guard !trimmedName.isEmpty, !isWorking else { return }
        isWorking = true
        if let vaultID {
            error = await model.updateVault(vaultID, name: trimmedName, colorIndex: colorIndex)
        } else {
            error = await model.addVault(named: trimmedName, colorIndex: colorIndex)
        }
        isWorking = false
        if error == nil { onFinish() }
    }
}
