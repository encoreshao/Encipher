import EncipherModels
import SwiftUI

/// Pages pushed from the home grid. Adding, editing and the generator are pages, not sheets.
enum VaultDestination: Hashable {
    case item(VaultItem.ID)
    case newItem(folder: String?)
    case generator
    case settings
}

enum VaultFilter: Hashable {
    case all
    case favorites
    case folder(String)

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: true
        case .favorites: item.isFavorite
        case .folder(let name): item.folder == name
        }
    }
}

struct VaultListView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [VaultDestination] = []
    @State private var filter = VaultFilter.all

    var body: some View {
        NavigationStack(path: $path) {
            VaultHomeView(filter: $filter) { path.append($0) }
                .navigationDestination(for: VaultDestination.self) { destination in
                    page(for: destination)
                }
        }
        .onChange(of: path) { model.recordActivity() }
        // Deleted here or on another device: leave its page instead of showing an empty one.
        .onChange(of: model.allItems.map(\.id)) { _, ids in
            path.removeAll { destination in
                if case .item(let id) = destination { !ids.contains(id) } else { false }
            }
        }
        .onChange(of: model.folders) { _, folders in
            if case .folder(let name) = filter, !folders.contains(name) {
                filter = .all
            }
        }
    }

    @ViewBuilder
    private func page(for destination: VaultDestination) -> some View {
        switch destination {
        case .item(let id):
            if let item = model.allItems.first(where: { $0.id == id }) {
                ItemDetailView(item: item)
            }
        case .newItem(let folder):
            ItemEditView(item: nil, folder: folder) { savedID in
                path.removeLast()
                if let savedID { path.append(.item(savedID)) }
            }
        case .generator:
            GeneratorView()
        case .settings:
            SettingsView()
        }
    }
}

private struct VaultHomeView: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: VaultFilter
    let open: (VaultDestination) -> Void

    private var items: [VaultItem] {
        model.items
            .filter(filter.includes)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private let columns = [GridItem(.adaptive(minimum: 158, maximum: 240), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                SearchField()
                FolderChips(filter: $filter)
                notices
                let items = items
                if items.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(items) { item in
                            ItemCard(item: item) { open(.item(item.id)) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(HomeBackground())
        .navigationTitle("Encipher")
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    private var header: some View {
        HStack(spacing: 8) {
            BrandMark()
                .frame(width: 34, height: 34)
            Text("Encipher")
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 2)
            Spacer(minLength: 4)
            HeaderButton(title: "Password Generator", systemImage: "dice") { open(.generator) }
            #if os(iOS)
            HeaderButton(title: "Settings", systemImage: "gearshape") { open(.settings) }
            #endif
            HeaderButton(title: "Lock", systemImage: "lock") { Task { await model.lock() } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button {
                open(.newItem(folder: currentFolder))
            } label: {
                Label("New Item", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(
                        LinearGradient(colors: [BrandMark.indigo, BrandMark.teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
                    .shadow(color: BrandMark.indigo.opacity(0.35), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n")
            .help("New Item (⌘N)")
        }
    }

    @ViewBuilder
    private var notices: some View {
        if model.otherVaultID != nil {
            OtherVaultNotice()
                .padding(14)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        if model.undecryptableCount > 0 {
            Label(
                "\(model.undecryptableCount) item(s) couldn't be decrypted on this device",
                systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(.orange)
        }
    }

    private var currentFolder: String? {
        if case .folder(let name) = filter { name } else { nil }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: model.searchText.isEmpty ? "rectangle.stack.badge.plus" : "magnifyingglass")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(model.searchText.isEmpty ? "No Items" : "No Results")
                .font(.title3.weight(.semibold))
            Text(emptyMessage)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if model.searchText.isEmpty {
                Button("Add Item") { open(.newItem(folder: currentFolder)) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var emptyMessage: String {
        if !model.searchText.isEmpty { return "Nothing matches “\(model.searchText)”." }
        switch filter {
        case .all: return "Add your first login or secure note."
        case .favorites: return "Star items to keep them here."
        case .folder: return "Move items here from their ⋯ menu, or drag them onto the folder."
        }
    }
}

private struct HeaderButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            Color.clear.background(.background)
            LinearGradient(
                colors: [BrandMark.indigo.opacity(0.08), .clear, BrandMark.teal.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

private struct SearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $model.searchText, prompt: Text("Search your vault"))
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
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
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(.thinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
        .background {
            Button("") { isFocused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }
}

/// Folders as a row of chips. New folders are named in place, like Finder and Notes.
private struct FolderChips: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: VaultFilter
    @State private var renamingFolder: String?
    @State private var folderName = ""
    @State private var folderPendingDelete: String?
    @FocusState private var isRenaming: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "All", systemImage: nil, count: model.allItems.count, isSelected: filter == .all) {
                    filter = .all
                }
                if model.allItems.contains(where: \.isFavorite) {
                    Chip(title: "Favorites", systemImage: "star.fill", count: nil, isSelected: filter == .favorites) {
                        filter = .favorites
                    }
                }
                ForEach(model.folders, id: \.self) { folder in
                    if renamingFolder == folder {
                        renameField
                    } else {
                        folderChip(folder)
                    }
                }
                Button(action: newFolder) {
                    Label("New Folder", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .foregroundStyle(.secondary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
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

    private func folderChip(_ folder: String) -> some View {
        Chip(
            title: folder,
            systemImage: "folder.fill",
            count: model.allItems.count { $0.folder == folder },
            isSelected: filter == .folder(folder)
        ) {
            filter = .folder(folder)
        }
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

    private var renameField: some View {
        TextField("Folder name", text: $folderName)
            .textFieldStyle(.plain)
            .font(.subheadline.weight(.medium))
            .focused($isRenaming)
            .onSubmit(commitRename)
            .onChange(of: isRenaming) { _, focused in
                if !focused { commitRename() }
            }
            .frame(width: 130)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
            .accessibilityIdentifier("folder.name")
    }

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
            if filter == .folder(folder) { filter = .folder(newName) }
        }
    }
}

private struct Chip: View {
    let title: String
    let systemImage: String?
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.caption)
                }
                Text(title)
                if let count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .opacity(0.7)
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .foregroundStyle(isSelected ? .white : .primary)
            .background {
                if isSelected {
                    Capsule().fill(LinearGradient(colors: [BrandMark.indigo, BrandMark.teal], startPoint: .leading, endPoint: .trailing))
                } else {
                    Capsule().fill(.thinMaterial)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.snappy, value: isSelected)
    }
}

/// A colourful card with one-tap copy buttons; tapping elsewhere opens the item.
private struct ItemCard: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let open: () -> Void
    @State private var isConfirmingDelete = false
    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            CardBackground(tint: item.tint)
                .overlay(alignment: .bottomTrailing) { watermark }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ItemIcon(item: item, size: 30)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.35)))
                    Spacer()
                    if item.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(BrandMark.amber)
                            .accessibilityLabel("Favorite")
                    }
                }
                Spacer(minLength: 12)
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(item.subtitle ?? item.kind.name)
                    .font(.caption)
                    .opacity(0.8)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let username = item.username {
                        CardCopyButton(title: "Copy Username", systemImage: "person.fill", value: username)
                    }
                    if let password = item.password {
                        CardCopyButton(title: "Copy Password", systemImage: "key.fill", value: password)
                    }
                }
                .padding(.top, 10)
            }
            .foregroundStyle(.white)
            .padding(14)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: item.tint.opacity(isHovering ? 0.45 : 0.25), radius: isHovering ? 14 : 8, y: isHovering ? 8 : 4)
        .scaleEffect(isHovering ? 1.02 : 1)
        .animation(.snappy(duration: 0.2), value: isHovering)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open", open)
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right", action: open)
            ItemActions(item: item) { isConfirmingDelete = true }
        }
        #if os(macOS)
        .draggable(item.id.uuidString)
        #endif
        .confirmationDialog("Delete “\(item.title)”?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) {
                Task { _ = await model.delete(id: item.id) }
            }
        } message: {
            Text("It will be removed from all your devices.")
        }
    }

    private var watermark: some View {
        Group {
            if let initial = item.initial {
                Text(initial)
                    .font(.system(size: 130, weight: .black, design: .rounded))
            } else {
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 90, weight: .bold))
            }
        }
        .foregroundStyle(.white.opacity(0.1))
        .offset(x: 14, y: 40)
        .accessibilityHidden(true)
    }
}

private struct CardCopyButton: View {
    let title: String
    let systemImage: String
    let value: String
    @State private var didCopy = false

    var body: some View {
        Button {
            Clipboard.copySecret(value)
            didCopy = true
        } label: {
            Image(systemName: didCopy ? "checkmark" : systemImage)
                .font(.system(size: 12, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 26)
                .background(.white.opacity(0.22), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

/// Shared by the card's context menu and the item page's More menu.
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
