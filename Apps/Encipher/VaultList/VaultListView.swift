import EncipherModels
import SwiftUI

/// Pages pushed from the home screen. Adding, editing and the generator are pages, not sheets.
enum VaultDestination: Hashable {
    case item(VaultItem.ID)
    case newItem(folder: String?)
    case generator
    case settings
    /// nil creates a vault.
    case vault(UUID?)
    case importPasswords
    case recentlyDeleted
    case passwordHealth
}

enum VaultFilter: Hashable {
    case all
    case folder(String)

    var folder: String? {
        if case .folder(let name) = self { name } else { nil }
    }

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: true
        case .folder(let name): item.folder == name
        }
    }
}

/// Search first, recently used logins stacked like Wallet passes, and one-tap copy everywhere.
struct VaultListView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var filter = VaultFilter.all

    var body: some View {
        Group {
            #if os(macOS)
            WideVaultView(filter: $filter)
            #else
            // iPad full screen and wide split views get the Mac layout; slide over and iPhone get the stack.
            if sizeClass == .regular {
                WideVaultView(filter: $filter)
            } else {
                PhoneVaultView(filter: $filter)
            }
            #endif
        }
        .overlay(alignment: .bottomTrailing) {
            if let notice = model.copyNotice {
                CopyToast(message: notice)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: model.copyNotice)
        .onChange(of: model.currentVault?.id) { filter = .all }
        .onChange(of: model.folders) { _, folders in
            if let folder = filter.folder, !folders.contains(folder) {
                filter = .all
            }
        }
    }
}

/// Builds the page for a destination; shared by the iPhone stack and the Mac detail pane.
private struct DestinationPage: View {
    @Environment(AppModel.self) private var model
    let destination: VaultDestination
    let finishNewItem: (VaultItem.ID?) -> Void
    let open: (VaultDestination) -> Void
    let close: () -> Void

    var body: some View {
        switch destination {
        case .item(let id):
            if let item = model.allItems.first(where: { $0.id == id }) {
                ItemDetailView(item: item)
                    .id(id)
                    .onAppear { model.markUsed(id) }
            }
        case .newItem(let folder):
            ItemEditView(item: nil, folder: folder, onFinish: finishNewItem)
        case .generator:
            GeneratorView()
        case .settings:
            SettingsView()
        case .vault(let id):
            VaultEditorView(vaultID: id, onFinish: close)
        case .importPasswords:
            ImportView()
        case .recentlyDeleted:
            RecentlyDeletedView()
        case .passwordHealth:
            PasswordHealthView(open: open)
        }
    }
}

#if os(iOS)
private struct PhoneVaultView: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: VaultFilter
    @State private var path: [VaultDestination] = []
    @State private var isDrawerOpen = false

    private var items: [VaultItem] { model.items.filter(filter.includes) }

    var body: some View {
        VaultDrawerContainer(isOpen: $isDrawerOpen, isEnabled: path.isEmpty) {
            VaultDrawer(open: { path.append($0) }, close: { isDrawerOpen = false })
        } content: {
            stack
        }
        .onChange(of: path) {
            model.recordActivity()
            if !path.isEmpty { isDrawerOpen = false }
        }
        .onChange(of: model.allItems.map(\.id)) { _, ids in
            path.removeAll { destination in
                if case .item(let id) = destination { !ids.contains(id) } else { false }
            }
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    SearchField()
                    FolderTabs(filter: $filter)
                    VaultNotices()
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 80)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.paper)
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Encipher")
            .navigationDestination(for: VaultDestination.self) { destination in
                DestinationPage(destination: destination, finishNewItem: { savedID in
                    path.removeLast()
                    if let savedID { path.append(.item(savedID)) }
                }, open: { path.append($0) }, close: { path.removeLast() })
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VaultMenuButton { path.append($0) }
                .accessibilityAction(named: "Show Vaults") { isDrawerOpen = true }
            Spacer(minLength: 4)
            CircleButton(title: "Password Generator", systemImage: "dice") { path.append(.generator) }
            CircleButton(title: "Settings", systemImage: "gearshape") { path.append(.settings) }
            CircleButton(title: "Lock", systemImage: "lock") { Task { await model.lock() } }
            CircleButton(title: "New Item", systemImage: "plus", isProminent: true) {
                path.append(.newItem(folder: filter.folder))
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        let items = items
        if !model.searchText.isEmpty {
            if items.isEmpty {
                EmptyVaultMessage(title: "No Results", message: "Nothing matches “\(model.searchText)”.", systemImage: "magnifyingglass")
            } else {
                SectionLabel("\(items.count) results")
                ForEach(items) { item in
                    ResultPass(item: item, query: model.searchText) { path.append(.item(item.id)) }
                        .contextMenu { ItemActions(item: item) }
                }
            }
        } else if items.isEmpty {
            EmptyVaultMessage(
                title: "No Items",
                message: filter.folder == nil ? LocalizedStringKey("Add your first login or secure note.") : LocalizedStringKey("Move items here from their ⋯ menu."),
                systemImage: "rectangle.stack"
            ) {
                Button("Add Item") { path.append(.newItem(folder: filter.folder)) }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            let recent = Array(model.recentFirst(items).prefix(4))
            SectionLabel("Recently used")
            PassStack(items: recent) { path.append(.item($0.id)) }
            if items.count > recent.count {
                (filter.folder.map(SectionLabel.init(verbatim:)) ?? SectionLabel("All items"))
                    .padding(.top, 8)
                VStack(spacing: 0) {
                    let sorted = items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    ForEach(sorted) { item in
                        Button { path.append(.item(item.id)) } label: {
                            PassRow(item: item)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu { ItemActions(item: item) }
                        if item.id != sorted.last?.id {
                            Divider().padding(.leading, 70)
                        }
                    }
                }
                .card()
            }
        }
    }
}
#endif

/// Vault rail, then the list column, then the selected item: a fixed layout rather than a split
/// view, so no sidebar button appears and nothing shifts under the window buttons.
private struct WideVaultView: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: VaultFilter
    @State private var selection: VaultDestination?
    @State private var deepLinkedItem: VaultItem.ID?

    private var items: [VaultItem] {
        let items = model.items.filter(filter.includes)
        guard model.searchText.isEmpty else { return items }
        return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        HStack(spacing: 0) {
            VaultRail(onAddVault: { selection = .vault(nil) }, onOpenSettings: { selection = .settings })
            Divider().ignoresSafeArea()
            listColumn
                .frame(width: 340)
            Divider().ignoresSafeArea()
            NavigationStack {
                if let selection {
                    DestinationPage(destination: selection, finishNewItem: { savedID in
                        self.selection = savedID.map(VaultDestination.item)
                    }, open: { self.selection = $0 }, close: { self.selection = nil })
                } else {
                    ContentUnavailableView {
                        Label("No Item Selected", systemImage: "rectangle.stack")
                    } description: {
                        Text("Choose an item, or press ⌘N to add one.")
                    }
                }
            }
            .id(selection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper.ignoresSafeArea())
        }
        #if os(macOS)
        .ignoresSafeArea(edges: .top)
        #endif
        .onChange(of: selection) { model.recordActivity() }
        .onChange(of: model.allItems.map(\.id)) { _, ids in
            if case .item(let id)? = selection, !ids.contains(id) { selection = nil }
        }
        .onChange(of: model.currentVault?.id) {
            selection = deepLinkedItem.map(VaultDestination.item)
            deepLinkedItem = nil
        }
        .task(id: model.phase == .unlocked ? model.pendingItemID : nil) {
            guard let id = model.pendingItemID, model.phase == .unlocked else { return }
            deepLinkedItem = id
            if await model.showVault(containing: id) { selection = .item(id) }
            deepLinkedItem = nil
            model.pendingItemID = nil
        }
    }

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    VaultMenuButton(font: .serif(24)) { selection = $0 }
                    Spacer()
                    CircleButton(title: "Password Generator", systemImage: "dice") { selection = .generator }
                    CircleButton(title: "New Item", systemImage: "plus", isProminent: true) {
                        selection = .newItem(folder: filter.folder)
                    }
                    .keyboardShortcut("n")
                }
                SearchField()
                FolderTabs(filter: $filter)
                VaultNotices()
            }
            .padding(.horizontal, 16)
            .padding(.top, Self.listTopInset)
            list
            HStack {
                Label(model.syncDescription, systemImage: "icloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { DashedDivider() }
        }
        .background(Theme.sidebar.ignoresSafeArea())
    }

    #if os(macOS)
    private static let listTopInset: CGFloat = 44
    #else
    private static let listTopInset: CGFloat = 16
    #endif

    private var list: some View {
        let items = items
        return List(selection: $selection) {
            ForEach(items) { item in
                PassRow(item: item)
                    .tag(VaultDestination.item(item.id))
                    .contextMenu { ItemActions(item: item) }
                    .draggable(item.id.uuidString)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlay {
            if items.isEmpty {
                if model.searchText.isEmpty {
                    EmptyVaultMessage(title: "No Items", message: "Press ⌘N to add one.", systemImage: "rectangle.stack")
                } else {
                    EmptyVaultMessage(title: "No Results", message: "Nothing matches “\(model.searchText)”.", systemImage: "magnifyingglass")
                }
            }
        }
    }
}

private struct CircleButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isProminent ? Color.white : .primary)
                .frame(width: 36, height: 36)
                .background(isProminent ? Color.accentColor : Theme.card, in: Circle())
                .overlay(Circle().strokeBorder(isProminent ? .clear : Theme.hairline))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

private struct SectionLabel: View {
    let text: Text

    init(_ key: LocalizedStringKey) {
        text = Text(key)
    }

    init(verbatim text: String) {
        self.text = Text(verbatim: text)
    }

    var body: some View {
        text
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

private struct VaultNotices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let release = model.updates.announced {
            UpdateNotice(version: release.version, page: release.page)
                .padding(14)
                .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if model.otherVaultID != nil {
            OtherVaultNotice()
                .padding(14)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if model.syncStatus == .accountChanged, !model.keepsSyncOff {
            AccountChangedNotice()
                .padding(14)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        ForEach(model.vaultsMissingFromICloud) { vault in
            MissingVaultNotice(vault: vault)
                .padding(14)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if model.unsentEditCount > 0 {
            UnsentEditsNotice()
                .padding(14)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        if model.undecryptableCount > 0 {
            Label(
                "\(model.undecryptableCount) item(s) couldn't be decrypted on this device",
                systemImage: "exclamationmark.triangle"
            )
            .font(.callout)
            .foregroundStyle(.orange)
        }
    }
}

struct EmptyVaultMessage<Actions: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let systemImage: String
    @ViewBuilder var actions: Actions

    init(title: LocalizedStringKey, message: LocalizedStringKey, systemImage: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 12) {
            IconTile(systemImage: systemImage, size: 56)
            Text(title)
                .font(.serif(22))
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            actions
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

private struct SearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(isFocused ? Color.accentColor : .secondary)
            TextField("Search", text: $model.searchText, prompt: Text("Search \(model.allItems.count) items"))
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($isFocused)
                .accessibilityIdentifier("vault.search")
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
            #if os(macOS)
            Text("⌘F")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
            #endif
        }
        .padding(.horizontal, 14)
        #if os(iOS)
        .frame(height: 48)
        .font(.title3)
        #else
        .frame(height: 34)
        #endif
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isFocused ? Color.accentColor : Theme.hairline, lineWidth: isFocused ? 2 : 1)
        }
        .background {
            Button("") { isFocused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }
}

/// Folders as underlined tabs. New folders are named in place, like Finder and Notes.
private struct FolderTabs: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: VaultFilter
    @State private var renamingFolder: String?
    @State private var folderName = ""
    @State private var folderPendingDelete: String?
    @FocusState private var isRenaming: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                tab(String(localized: "All"), isSelected: filter == .all) { filter = .all }
                ForEach(model.folders, id: \.self) { folder in
                    if renamingFolder == folder {
                        renameField
                    } else {
                        tab(folder, isSelected: filter == .folder(folder)) { filter = .folder(folder) }
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { startRenaming(folder) }
                                Button("Delete Folder…", systemImage: "trash", role: .destructive) { folderPendingDelete = folder }
                            }
                            .dropDestination(for: String.self) { ids, _ in
                                let ids = Set(ids.compactMap(UUID.init(uuidString:)))
                                Task { _ = await model.moveItems(ids, toFolder: folder) }
                                return !ids.isEmpty
                            }
                    }
                }
                Button(action: newFolder) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Folder")
                .help("New Folder")
            }
            .padding(.vertical, 2)
        }
        .confirmationDialog(
            "Delete folder “\(folderPendingDelete ?? "")”?",
            isPresented: Binding(get: { folderPendingDelete != nil }, set: { if !$0 { folderPendingDelete = nil } })
        ) {
            Button("Delete Folder", role: .destructive) {
                if let folder = folderPendingDelete {
                    Task { _ = await model.deleteFolder(folder) }
                }
            }
        } message: {
            Text("The items in it stay in your vault.")
        }
    }

    private func tab(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .padding(.bottom, 6)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Capsule().fill(.primary).frame(height: 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.snappy, value: isSelected)
    }

    private var renameField: some View {
        TextField("Folder name", text: $folderName)
            .textFieldStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .focused($isRenaming)
            .onSubmit(commitRename)
            .onChange(of: isRenaming) { _, focused in
                if !focused { commitRename() }
            }
            .frame(width: 120)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityIdentifier("folder.name")
    }

    private func newFolder() {
        var name = String(localized: "New Folder")
        var suffix = 2
        while !model.createFolder(named: name) {
            name = String(localized: "New Folder \(suffix)")
            suffix += 1
        }
        startRenaming(name)
    }

    private func startRenaming(_ folder: String) {
        folderName = folder
        renamingFolder = folder
        isRenaming = true
    }

    private func commitRename() {
        guard let folder = renamingFolder else { return }
        renamingFolder = nil
        let newName = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTaken = model.folders.contains { $0 != folder && $0.caseInsensitiveCompare(newName) == .orderedSame }
        guard !newName.isEmpty, newName != folder, !isTaken else { return }
        Task {
            _ = await model.renameFolder(folder, to: newName)
            if filter == .folder(folder) { filter = .folder(newName) }
        }
    }
}

/// Shared by context menus and the item page's More menu.
struct ItemActions: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    var onDelete: (() -> Void)?

    var body: some View {
        ForEach(CopyField.available(in: item), id: \.self) { field in
            Button(field.accessibilityTitle, systemImage: field.symbol) { model.copy(field, from: item) }
        }
        Divider()
        Button(
            item.isFavorite ? LocalizedStringKey("Remove from Favorites") : LocalizedStringKey("Add to Favorites"),
            systemImage: item.isFavorite ? "star.slash" : "star"
        ) {
            Task { _ = await model.setFavorite(!item.isFavorite, for: item.id) }
        }
        if model.vaults.count > 1 {
            Menu("Move to Vault", systemImage: "rectangle.stack") {
                ForEach(model.vaults) { vault in
                    Button(vault.name) {
                        Task { _ = await model.moveItem(item.id, toVault: vault.id) }
                    }
                    .disabled(vault.id == model.currentVault?.id)
                }
            }
        }
        Menu("Move to Folder", systemImage: "folder") {
            Button("No Folder") { move(to: nil) }
                .disabled(item.folder == nil)
            if !model.folders.isEmpty {
                Divider()
            }
            ForEach(model.folders, id: \.self) { folder in
                Button(folder) { move(to: folder) }
                    .disabled(item.folder == folder)
            }
        }
        if let onDelete {
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    private func move(to folder: String?) {
        Task { _ = await model.moveItems([item.id], toFolder: folder) }
    }
}
