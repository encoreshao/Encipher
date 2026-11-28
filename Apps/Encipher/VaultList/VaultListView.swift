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

struct VaultListView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: VaultDestination?

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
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
                ForEach(model.items) { item in
                    ItemRow(item: item).tag(VaultDestination.item(item.id))
                }
            }
            .navigationTitle("Encipher")
            .searchable(text: $model.searchText)
            .overlay {
                if model.items.isEmpty {
                    ContentUnavailableView(
                        model.searchText.isEmpty ? "No Items" : "No Results",
                        systemImage: "key"
                    )
                }
            }
            #if os(iOS)
            .toolbar { actions }
            #else
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 400)
            #endif
        } detail: {
            detail
        }
        #if os(macOS)
        // Attached to the whole split view so the actions sit in the window toolbar rather than
        // the narrow sidebar section, where macOS hides them behind an overflow button.
        .toolbar { actions }
        #endif
        .onChange(of: selection) { model.recordActivity() }
        // Deleted here or on another device: on iPhone this pops back to the list instead of an empty page.
        .onChange(of: model.allItems.map(\.id)) { _, ids in
            if case .item(let id)? = selection, !ids.contains(id) {
                selection = nil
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
            ItemEditView(item: nil) { savedID in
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

    private var placeholder: some View {
        ContentUnavailableView("Select an Item", systemImage: "lock.rectangle.stack")
    }

    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem {
            Button { selection = .newItem } label: { Label("New Item", systemImage: "plus") }
                .keyboardShortcut("n")
        }
        ToolbarItem {
            Button { selection = .generator } label: { Label("Password Generator", systemImage: "dice") }
        }
        ToolbarItem {
            Button { Task { await model.lock() } } label: { Label("Lock", systemImage: "lock") }
                .keyboardShortcut("l", modifiers: [.command, .shift])
        }
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            Button { selection = .settings } label: { Label("Settings", systemImage: "gear") }
        }
        #endif
    }
}

private struct ItemRow: View {
    let item: VaultItem

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(item.title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    private var subtitle: String? {
        switch item.content {
        case .login(let login): login.username.isEmpty ? nil : login.username
        case .passkey(let passkey): passkey.username
        case .card(let card): card.cardholderName
        case .identity(let identity): identity.email.isEmpty ? nil : identity.email
        case .secureNote: nil
        }
    }

    private var symbol: String {
        switch item.content {
        case .login: "key"
        case .passkey: "person.badge.key"
        case .card: "creditcard"
        case .identity: "person.text.rectangle"
        case .secureNote: "note.text"
        }
    }
}
