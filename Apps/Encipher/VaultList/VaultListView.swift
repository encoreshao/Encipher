import EncipherModels
import SwiftUI

/// What the detail pane (a pushed page on iPhone) shows. Adding, editing and the generator
/// all live here rather than in sheets.
enum VaultDestination: Hashable {
    case item(VaultItem.ID)
    case newItem
    case generator
    case settings
}

enum SidebarItem: Hashable {
    case all
    case favorites
    case kind(ItemKind)
    case folder(String)

    var title: String {
        switch self {
        case .all: "All Items"
        case .favorites: "Favorites"
        case .kind(let kind): kind.pluralName
        case .folder(let name): name
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .favorites: "star"
        case .kind(let kind): kind.symbol
        case .folder: "folder"
        }
    }

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: true
        case .favorites: item.isFavorite
        case .kind(let kind): item.kind == kind
        case .folder(let name): item.folder == name
        }
    }
}

struct VaultListView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem? = .all
    @State private var selection: VaultDestination?
    @State private var compactColumn = NavigationSplitViewColumn.content

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            SidebarView(selection: $sidebarSelection)
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
                #else
                .toolbar { sidebarActions }
                #endif
        } content: {
            ItemListView(filter: sidebarSelection ?? .all, selection: $selection)
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
                #else
                .toolbar { listActions }
                #endif
        } detail: {
            detail
        }
        #if os(macOS)
        // On the whole split view so the buttons sit in the window toolbar instead of an overflow menu.
        .toolbar { listActions }
        #endif
        .onChange(of: selection) { model.recordActivity() }
        // Deleted here or on another device: on iPhone this pops back to the list instead of an empty page.
        .onChange(of: model.allItems.map(\.id)) { _, ids in
            if case .item(let id)? = selection, !ids.contains(id) {
                selection = nil
            }
        }
        .onChange(of: model.folders) { _, folders in
            if case .folder(let name)? = sidebarSelection, !folders.contains(name) {
                sidebarSelection = .all
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .item(let id)?:
            if let item = model.allItems.first(where: { $0.id == id }) {
                ItemDetailView(item: item)
                    .id(id)
            } else {
                placeholder
            }
        case .newItem?:
            ItemEditView(item: nil, folder: currentFolder) { savedID in
                selection = savedID.map(VaultDestination.item)
            }
        case .generator?:
            GeneratorView()
        case .settings?:
            NavigationStack { SettingsView() }
        case nil:
            placeholder
        }
    }

    private var currentFolder: String? {
        if case .folder(let name)? = sidebarSelection { name } else { nil }
    }

    private var placeholder: some View {
        ContentUnavailableView {
            Label("No Item Selected", systemImage: "lock.rectangle.stack")
        } description: {
            Text("Choose an item from the list, or add a new one.")
        }
    }

    @ToolbarContentBuilder
    private var listActions: some ToolbarContent {
        ToolbarItem {
            Button { selection = .generator } label: { Label("Password Generator", systemImage: "dice") }
                .help("Password Generator")
        }
        ToolbarItem {
            Button { selection = .newItem } label: { Label("New Item", systemImage: "plus") }
                .keyboardShortcut("n")
                .help("New Item (⌘N)")
        }
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private var sidebarActions: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { selection = .settings } label: { Label("Settings", systemImage: "gear") }
        }
        ToolbarItem {
            Button { Task { await model.lock() } } label: { Label("Lock", systemImage: "lock") }
        }
    }
    #endif
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?
    @State private var renamingFolder: String?
    @State private var folderName = ""
    @State private var folderPendingDelete: String?
    @FocusState private var isRenaming: Bool

    var body: some View {
        List(selection: $selection) {
            if model.otherVaultID != nil {
                OtherVaultNotice()
            }
            if model.undecryptableCount > 0 {
                Label(
                    "\(model.undecryptableCount) item(s) couldn't be decrypted on this device",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }

            Section {
                row(.all)
                if count(.favorites) > 0 {
                    row(.favorites)
                }
                ForEach(ItemKind.allCases, id: \.self) { kind in
                    if count(.kind(kind)) > 0 {
                        row(.kind(kind))
                    }
                }
            }

            Section("Folders") {
                ForEach(model.folders, id: \.self) { folder in
                    folderRow(folder)
                }
                Button(action: newFolder) {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Encipher")
        #if os(macOS)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        #endif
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

    private func count(_ item: SidebarItem) -> Int {
        model.allItems.count(where: item.includes)
    }

    private func row(_ item: SidebarItem) -> some View {
        Label(item.title, systemImage: item.symbol)
            .badge(count(item))
            .tag(item)
    }

    @ViewBuilder
    private func folderRow(_ folder: String) -> some View {
        if renamingFolder == folder {
            Label {
                TextField("Folder name", text: $folderName)
                    .focused($isRenaming)
                    .onSubmit(commitRename)
                    .onChange(of: isRenaming) { _, focused in
                        if !focused { commitRename() }
                    }
                    .accessibilityIdentifier("folder.name")
            } icon: {
                Image(systemName: "folder")
            }
        } else {
            row(.folder(folder))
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

    /// Like Finder and Notes: the folder appears straight away with its name ready to type.
    private func newFolder() {
        var name = "New Folder"
        var suffix = 2
        while !model.createFolder(named: name) {
            name = "New Folder \(suffix)"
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
            if selection == .folder(folder) { selection = .folder(newName) }
        }
    }

    #if os(macOS)
    private var footer: some View {
        HStack {
            Label(model.syncDescription, systemImage: "icloud")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button { Task { await model.lock() } } label: { Label("Lock", systemImage: "lock") }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .help("Lock Encipher (⇧⌘L)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
    #endif
}

struct ItemListView: View {
    @Environment(AppModel.self) private var model
    let filter: SidebarItem
    @Binding var selection: VaultDestination?
    @State private var pendingDelete: VaultItem?

    private var filteredItems: [VaultItem] {
        model.items
            .filter(filter.includes)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        @Bindable var model = model
        let items = filteredItems
        List(selection: $selection) {
            ForEach(items) { item in
                ItemRow(item: item)
                    .tag(VaultDestination.item(item.id))
                    .contextMenu {
                        ItemActions(item: item) { pendingDelete = item }
                    }
                    #if os(macOS)
                    .draggable(item.id.uuidString)
                    #endif
            }
        }
        .navigationTitle(filter.title)
        .searchable(text: $model.searchText)
        .overlay {
            if items.isEmpty {
                if model.searchText.isEmpty {
                    ContentUnavailableView {
                        Label("No Items", systemImage: filter.symbol)
                    } description: {
                        Text(emptyDescription)
                    } actions: {
                        Button("Add Item") { selection = .newItem }
                    }
                } else {
                    ContentUnavailableView.search(text: model.searchText)
                }
            }
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.title ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let id = pendingDelete?.id {
                    Task { _ = await model.delete(id: id) }
                }
            }
        } message: {
            Text("It will be removed from all your devices.")
        }
    }

    private var emptyDescription: String {
        switch filter {
        case .folder: "Drag items here, or choose Move to Folder."
        case .favorites: "Mark items as favorites to find them quickly."
        default: "Add your first login or secure note."
        }
    }
}

private struct ItemRow: View {
    let item: VaultItem

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.vertical, 2)
    }
}

/// Shared by the list's context menu and the item page's More menu.
struct ItemActions: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let onDelete: () -> Void

    var body: some View {
        if let username = item.username {
            Button("Copy Username", systemImage: "person") { Clipboard.copySecret(username) }
        }
        if let password = item.password {
            Button("Copy Password", systemImage: "key") { Clipboard.copySecret(password) }
        }
        Divider()
        Button(
            item.isFavorite ? "Remove from Favorites" : "Add to Favorites",
            systemImage: item.isFavorite ? "star.slash" : "star"
        ) {
            Task { _ = await model.setFavorite(!item.isFavorite, for: item.id) }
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
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive, action: onDelete)
    }

    private func move(to folder: String?) {
        Task { _ = await model.moveItems([item.id], toFolder: folder) }
    }
}
