import EncipherVault
import SwiftUI

typealias VaultSummary = VaultSession.VaultSummary

extension VaultSummary {
    var color: Color { ItemIcon.palette[colorIndex % ItemIcon.palette.count] }
}

/// A vault's square badge: its logo or website's icon when it has one, otherwise its colour
/// and initial, like a workspace icon in Slack.
struct VaultBadge: View {
    @Environment(AppModel.self) private var model
    let name: String
    let color: Color
    var website: String?
    var logoURL: String?
    var size: CGFloat = 40

    init(name: String, color: Color, website: String? = nil, logoURL: String? = nil, size: CGFloat = 40) {
        self.name = name
        self.color = color
        self.website = website
        self.logoURL = logoURL
        self.size = size
    }

    init(_ vault: VaultSummary, size: CGFloat = 40) {
        self.init(name: vault.name, color: vault.color, website: vault.website, logoURL: vault.logoURL, size: size)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Group {
            if let logo = model.websiteIcons.vaultLogo(website: website, logoURL: logoURL) {
                shape
                    .fill(.white)
                    .overlay {
                        logo
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(size * 0.14)
                    }
                    .overlay(shape.strokeBorder(.black.opacity(0.08)))
            } else {
                shape
                    .fill(color)
                    .overlay {
                        Text(name.first.map { String($0).uppercased() } ?? "?")
                            .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .task(id: [website, logoURL]) { await model.websiteIcons.loadVaultLogo(website: website, logoURL: logoURL) }
        .accessibilityHidden(true)
    }
}

/// The Slack-style column of vaults at the window's left edge (Mac and iPad). ⌘1–⌘9 switch between them.
struct VaultRail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    let onAddVault: () -> Void
    /// iPad only; the Mac opens its Settings window.
    var onOpenSettings: () -> Void = {}
    @GestureState private var drag: VaultDrag?
    @State private var cellHeight: CGFloat = 77
    private static let spacing: CGFloat = 14

    private struct VaultDrag {
        let index: Int
        let translation: CGFloat
        let steps: Int
    }

    var body: some View {
        VStack(spacing: Self.spacing) {
            ForEach(Array(model.vaults.enumerated()), id: \.element.id) { index, vault in
                VaultRailButton(vault: vault, index: index)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cellHeight = $0 }
                    .offset(y: dragOffset(at: index))
                    .zIndex(drag?.index == index ? 1 : 0)
                    .animation(.snappy(duration: 0.2), value: drag?.steps)
                    .highPriorityGesture(reorderGesture(for: vault.id, at: index))
                    .contextMenu { VaultMoveButtons(vaultID: vault.id) }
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
            settingsButton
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
        .padding(.top, Self.topInset)
        .padding(.bottom, 16)
        .frame(width: 84)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar.ignoresSafeArea())
    }

    /// The dragged vault follows the pointer; the ones it passes step aside.
    private func dragOffset(at index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.index { return drag.translation }
        let target = drag.index + drag.steps
        if index > drag.index, index <= target { return -(cellHeight + Self.spacing) }
        if index < drag.index, index >= target { return cellHeight + Self.spacing }
        return 0
    }

    private func reorderGesture(for id: UUID, at index: Int) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in
                drag = VaultDrag(index: index, translation: value.translation.height, steps: steps(for: value, from: index))
            }
            .onEnded { value in
                let steps = steps(for: value, from: index)
                Task { await model.moveVault(id, by: steps) }
            }
    }

    private func steps(for value: DragGesture.Value, from index: Int) -> Int {
        let steps = Int((value.translation.height / (cellHeight + Self.spacing)).rounded())
        return min(max(steps, -index), model.vaults.count - 1 - index)
    }

    #if os(macOS)
    private static let topInset: CGFloat = 56
    #else
    private static let topInset: CGFloat = 16
    #endif

    @ViewBuilder
    private var settingsButton: some View {
        let icon = Image(systemName: "gearshape")
            .font(.system(size: 17))
            .frame(width: 40, height: 32)
        #if os(macOS)
        SettingsLink { icon }
        #else
        Button(action: onOpenSettings) { icon }
            .accessibilityLabel("Settings")
        #endif
    }
}

struct VaultMoveButtons: View {
    @Environment(AppModel.self) private var model
    let vaultID: UUID

    var body: some View {
        Button("Move Up", systemImage: "arrow.up") { Task { await model.moveVault(vaultID, by: -1) } }
            .disabled(model.vaults.first?.id == vaultID)
        Button("Move Down", systemImage: "arrow.down") { Task { await model.moveVault(vaultID, by: 1) } }
            .disabled(model.vaults.last?.id == vaultID)
    }
}

/// The current vault gets a pill at the rail's edge and a ring in its own colour, lifted off
/// the rail by a soft glow; the others brighten and show a short pill on hover or keyboard focus.
private struct VaultRailButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let vault: VaultSummary
    let index: Int
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private var isCurrent: Bool { vault.id == model.currentVault?.id }
    private var isHighlighted: Bool { isHovering || isFocused }

    var body: some View {
        Button {
            Task { await model.switchVault(to: vault.id) }
        } label: {
            VStack(spacing: 5) {
                VaultBadge(vault)
                    .padding(3)
                    .background {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(isCurrent ? ringGap : .clear)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(isCurrent ? vault.color : .clear, lineWidth: 2)
                    }
                    .shadow(color: isCurrent ? vault.color.opacity(colorScheme == .dark ? 0.45 : 0.35) : .clear, radius: 8, y: 3)
                    .scaleEffect(isHighlighted && !isCurrent ? 1.06 : 1)
                    .opacity(isCurrent || isHighlighted ? 1 : 0.82)
                Text(vault.name)
                    .font(.system(size: 10, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 64)
            }
            .frame(width: 84)
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3, style: .continuous)
                    .fill(isCurrent ? vault.color : Color.primary.opacity(0.35))
                    .frame(width: 4, height: isCurrent ? 28 : (isHighlighted ? 10 : 0))
                    .offset(y: -9)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The system ring is a rectangle around the whole 84pt cell; focus shows as the hover highlight instead.
        .focusEffectDisabled()
        .focused($isFocused)
        .onHover { isHovering = $0 }
        .animation(.snappy(duration: 0.22), value: isCurrent)
        .animation(.snappy(duration: 0.18), value: isHighlighted)
        .help(index < 9 ? "\(vault.name) (⌘\(index + 1))" : vault.name)
        .accessibilityLabel(vault.name)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .modifier(NumberShortcut(index: index))
    }

    /// The thin gap between badge and ring: white in light mode, so the ring reads as a frame.
    private var ringGap: Color { colorScheme == .dark ? Color.black.opacity(0.35) : .white }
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

/// The current vault's name; opens a Slack-style menu for that vault.
struct VaultMenuButton: View {
    @Environment(AppModel.self) private var model
    var font: Font = .serif(32)
    let open: (VaultDestination) -> Void
    @State private var isShowingMenu = false

    /// The Mac names the anchor's edge to open from; iOS names the popover's edge that carries the arrow.
    /// Both mean "drop down below the vault name".
    #if os(macOS)
    private static let arrowEdge = Edge.bottom
    #else
    private static let arrowEdge = Edge.top
    #endif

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
        .popover(isPresented: $isShowingMenu, arrowEdge: Self.arrowEdge) {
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
                    VaultBadge(vault, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vault.name)
                            .font(.headline)
                        if let host = vault.website.flatMap(WebsiteIcons.host(fromWebsite:)) {
                            Text(verbatim: host)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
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
                VaultMenuRow(title: "Edit Vault…", systemImage: "pencil") { open(.vault(vault.id)) }
                VaultMenuRow(title: "Import Passwords…", systemImage: "square.and.arrow.down") { open(.importPasswords) }
                VaultMenuRow(title: "Password Health", systemImage: "checkmark.shield") { open(.passwordHealth) }
                VaultMenuRow(title: "Recently Deleted", systemImage: "trash") { open(.recentlyDeleted) }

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
                    VaultBadge(badge, size: 22)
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

/// Creates a vault, or edits or deletes one. A page, not a sheet.
struct VaultEditorView: View {
    @Environment(AppModel.self) private var model
    let vaultID: UUID?
    let onFinish: () -> Void

    @State private var name = ""
    @State private var colorIndex = 1
    @State private var website = ""
    @State private var logoURL = ""
    /// Trails the fields by a moment so typing doesn't fetch an icon per keystroke.
    @State private var previewLogo = LogoSource()
    @State private var error: String?
    @State private var isConfirmingDelete = false
    @State private var isWorking = false

    private var vault: VaultSummary? { vaultID.flatMap { id in model.vaults.first { $0.id == id } } }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var logoSource: LogoSource { LogoSource(website: website.trimmedOrNil, logoURL: logoURL.trimmedOrNil) }
    private var isLogoURLInvalid: Bool { logoSource.logoURL != nil && WebsiteIcons.logoURL(from: logoSource.logoURL) == nil }
    private var canSave: Bool { !trimmedName.isEmpty && !isLogoURLInvalid && !isWorking }

    private struct LogoSource: Equatable {
        var website: String?
        var logoURL: String?
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    VaultBadge(
                        name: trimmedName.isEmpty ? "?" : trimmedName, color: ItemIcon.palette[colorIndex % ItemIcon.palette.count],
                        website: previewLogo.website, logoURL: previewLogo.logoURL, size: 52
                    )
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
                TextField("Website", text: $website, prompt: Text(verbatim: "example.com"))
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("vault.website")
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                TextField("Logo URL", text: $logoURL, prompt: Text("Optional, https://…"))
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("vault.logoURL")
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
            } header: {
                Text("Icon")
            } footer: {
                if isLogoURLInvalid {
                    Text("The logo URL must be an https:// link to a PNG, JPEG, GIF or ICO image.")
                        .foregroundStyle(.red)
                } else {
                    Text("The vault uses the website's own icon, or the image at the logo URL if you add one. Without either it shows its colour and initial.")
                }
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
        .paperForm()
        .navigationTitle(vaultID == nil ? LocalizedStringKey("New Vault") : LocalizedStringKey("Edit Vault"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(vaultID == nil ? LocalizedStringKey("Create") : LocalizedStringKey("Save")) { Task { await save() } }
                    .disabled(!canSave)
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
                    .disabled(!canSave)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Theme.paper)
            .overlay(alignment: .bottom) { DashedDivider() }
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
            Text("Its \(vault?.itemCount ?? 0) item(s) will be removed from all your devices and from iCloud.") + Text(" ") + Text("Items in Recently Deleted are removed too.")
        }
        .onAppear {
            if let vault {
                name = vault.name
                colorIndex = vault.colorIndex
                website = vault.website ?? ""
                logoURL = vault.logoURL ?? ""
                previewLogo = logoSource
            } else {
                colorIndex = model.vaults.count % ItemIcon.palette.count
            }
        }
        .task(id: logoSource) {
            guard logoSource != previewLogo else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            previewLogo = logoSource
        }
    }

    private func save() async {
        guard canSave else { return }
        isWorking = true
        let logo = logoSource
        if let vaultID {
            error = await model.updateVault(vaultID, name: trimmedName, colorIndex: colorIndex, website: logo.website, logoURL: logo.logoURL)
        } else {
            error = await model.addVault(named: trimmedName, colorIndex: colorIndex, website: logo.website, logoURL: logo.logoURL)
        }
        isWorking = false
        if error == nil { onFinish() }
    }
}

private extension String {
    var trimmedOrNil: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
