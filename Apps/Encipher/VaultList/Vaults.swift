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
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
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

            Button {
                appearance = colorScheme == .dark ? .light : .dark
            } label: {
                Image(systemName: colorScheme == .dark ? "sun.max" : "moon")
                    .font(.system(size: 17))
                    .frame(width: 40, height: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(colorScheme == .dark ? LocalizedStringKey("Switch to Light Mode") : LocalizedStringKey("Switch to Dark Mode"))
            .accessibilityLabel(colorScheme == .dark ? LocalizedStringKey("Light Mode") : LocalizedStringKey("Dark Mode"))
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
        // Clears the close, minimise and zoom buttons, which sit over the rail's top.
        .padding(.top, 56)
        .padding(.bottom, 16)
        .frame(width: 84)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.06))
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

/// The current vault's name; opens a Slack-style menu for that vault.
struct VaultMenuButton: View {
    @Environment(AppModel.self) private var model
    var font: Font = .largeTitle.bold()
    let open: (VaultDestination) -> Void
    @State private var isShowingMenu = false

    var body: some View {
        Button {
            isShowingMenu.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(model.currentVault?.name ?? "Encipher")
                    .font(font)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isShowingMenu ? 180 : 0))
            }
            .foregroundStyle(.primary)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Vault: \(model.currentVault?.name ?? "")")
        .accessibilityIdentifier("vault.switcher")
        .animation(.snappy, value: isShowingMenu)
        .popover(isPresented: $isShowingMenu, arrowEdge: .bottom) {
            VaultMenu { destination in
                isShowingMenu = false
                open(destination)
            } dismiss: {
                isShowingMenu = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// What you can do with the current vault. On the Mac the rail adds and switches vaults; on
/// iPhone, which has no rail, the other vaults and New Vault are listed here too.
private struct VaultMenu: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    let open: (VaultDestination) -> Void
    let dismiss: () -> Void

    var body: some View {
        if let vault = model.currentVault {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VaultBadge(name: vault.name, color: vault.color, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vault.name)
                            .font(.headline)
                        (vault.isMain ? Text("\(vault.itemCount) items · Main vault") : Text("\(vault.itemCount) items · Own encryption key"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)

                #if os(iOS)
                let others = model.vaults.filter { $0.id != vault.id }
                if !others.isEmpty {
                    Divider()
                    ForEach(others) { other in
                        VaultMenuRow(verbatimTitle: other.name, badge: other) {
                            dismiss()
                            Task { await model.switchVault(to: other.id) }
                        }
                    }
                }
                VaultMenuRow(title: "New Vault…", systemImage: "plus") { open(.vault(nil)) }
                #endif

                Divider()
                VaultMenuRow(title: "Edit Name & Color…", systemImage: "pencil") { open(.vault(vault.id)) }
                VaultMenuRow(title: "Import Passwords…", systemImage: "square.and.arrow.down") { open(.importPasswords) }

                Divider()
                #if os(macOS)
                VaultMenuRow(title: "Settings…", systemImage: "gearshape", shortcut: "⌘,") {
                    dismiss()
                    openSettings()
                }
                #else
                VaultMenuRow(title: "Settings", systemImage: "gearshape") { open(.settings) }
                #endif
                VaultMenuRow(title: "Lock Encipher", systemImage: "lock", shortcut: "⇧⌘L") {
                    dismiss()
                    Task { await model.lock() }
                }
                if !vault.isMain {
                    Divider()
                    VaultMenuRow(title: "Delete “\(vault.name)”…", systemImage: "trash", isDestructive: true) {
                        open(.vault(vault.id))
                    }
                }
            }
            .padding(.vertical, 6)
            .frame(width: 300)
        }
    }
}

private struct VaultMenuRow: View {
    let title: Text
    var systemImage: String?
    var badge: VaultSummary?
    var shortcut: String?
    var isDestructive = false
    let action: () -> Void
    @State private var isHovering = false

    init(title: LocalizedStringKey, systemImage: String, shortcut: String? = nil, isDestructive: Bool = false, action: @escaping () -> Void) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.isDestructive = isDestructive
        self.action = action
    }

    init(verbatimTitle: String, badge: VaultSummary, action: @escaping () -> Void) {
        self.title = Text(verbatim: verbatimTitle)
        self.badge = badge
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let badge {
                    VaultBadge(name: badge.name, color: badge.color, size: 22)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .frame(width: 22)
                }
                title
                Spacer()
                #if os(macOS)
                if let shortcut {
                    Text(shortcut)
                        .font(.callout)
                        .foregroundStyle(isHovering ? Color.white.opacity(0.8) : .secondary)
                }
                #endif
            }
            .foregroundStyle(isHovering ? .white : (isDestructive ? .red : .primary))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isHovering ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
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
                vault?.isMain == true
                    ? Text("Your main vault opens with your master password, recovery key or Touch ID / Face ID.")
                    : Text("Each vault has its own encryption key, kept inside your main vault, so unlocking Encipher opens every vault on all your devices.")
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
        .navigationTitle(vaultID == nil ? LocalizedStringKey("New Vault") : LocalizedStringKey("Edit Vault"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(vaultID == nil ? LocalizedStringKey("Create") : LocalizedStringKey("Save")) { Task { await save() } }
                    .disabled(trimmedName.isEmpty || isWorking)
            }
        }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button("Cancel", action: onFinish)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                (vaultID == nil ? Text("New Vault") : Text("Edit Vault")).font(.headline)
                Spacer()
                Button(vaultID == nil ? LocalizedStringKey("Create") : LocalizedStringKey("Save")) { Task { await save() } }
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
