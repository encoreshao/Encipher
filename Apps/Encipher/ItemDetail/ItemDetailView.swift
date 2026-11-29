import EncipherModels
import SwiftUI

struct ItemDetailView: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem

    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var error: String?

    var body: some View {
        if isEditing {
            ItemEditView(item: item) { _ in isEditing = false }
        } else {
            details
        }
    }

    private var details: some View {
        Form {
            Section {
                header
            }

            content

            if !item.notes.isEmpty {
                Section("Notes") {
                    Text(item.notes)
                        .textSelection(.enabled)
                }
            }

            if !item.passwordHistory.isEmpty {
                Section("Password History") {
                    ForEach(Array(item.passwordHistory.reversed().enumerated()), id: \.offset) { _, entry in
                        CopyRow(
                            label: entry.retiredAt.formatted(date: .abbreviated, time: .shortened),
                            value: entry.password,
                            isSecret: true
                        )
                    }
                }
            }

            Section {
            } footer: {
                Text("Created \(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · Modified \(item.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        #if os(iOS)
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem {
                Button {
                    Task { error = await model.setFavorite(!item.isFavorite, for: item.id) }
                } label: {
                    Label(
                        item.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: item.isFavorite ? "star.fill" : "star"
                    )
                }
                .help(item.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            }
            ToolbarItem {
                Button("Edit") { isEditing = true }
                    .keyboardShortcut("e")
                    .help("Edit (⌘E)")
            }
            ToolbarItem {
                Menu {
                    ItemActions(item: item) { isConfirmingDelete = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
        }
        .confirmationDialog("Delete “\(item.title)”?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) {
                Task { error = await model.delete(id: item.id) }
            }
        } message: {
            Text("It will be removed from all your devices.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ItemIcon(item: item, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: 10) {
                    Text(item.kind.name)
                    if let folder = item.folder {
                        Label(folder, systemImage: "folder")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var content: some View {
        switch item.content {
        case .login(let login):
            Section {
                if !login.username.isEmpty {
                    CopyRow(label: "Username", value: login.username)
                }
                CopyRow(label: "Password", value: login.password, isSecret: true)
                if let totp = login.totp {
                    TOTPRow(config: totp)
                }
            }
            if !login.urls.isEmpty {
                Section("Websites") {
                    ForEach(login.urls, id: \.value) { url in
                        WebsiteRow(address: url.value)
                    }
                }
            }
        case .passkey(let passkey):
            Section {
                LabeledContent("Website", value: passkey.relyingPartyID)
                LabeledContent("Username", value: passkey.username)
            }
        case .card(let card):
            Section {
                CopyRow(label: "Cardholder", value: card.cardholderName)
                CopyRow(label: "Number", value: card.number, isSecret: true)
                if let month = card.expiryMonth, let year = card.expiryYear {
                    LabeledContent("Expires", value: String(format: "%02d/%d", month, year))
                }
                if !card.securityCode.isEmpty {
                    CopyRow(label: "Security Code", value: card.securityCode, isSecret: true)
                }
            }
        case .identity(let identity):
            Section {
                CopyRow(label: "Name", value: identity.fullName)
                if !identity.email.isEmpty { CopyRow(label: "Email", value: identity.email) }
                if !identity.phone.isEmpty { CopyRow(label: "Phone", value: identity.phone) }
                if !identity.address.isEmpty { CopyRow(label: "Address", value: identity.address) }
            }
        case .secureNote:
            EmptyView()
        }

        if !item.customFields.isEmpty {
            Section("Other Fields") {
                ForEach(Array(item.customFields.enumerated()), id: \.offset) { _, field in
                    CopyRow(label: field.label, value: field.value, isSecret: field.isConcealed)
                }
            }
        }
    }
}

private struct WebsiteRow: View {
    let address: String

    private var url: URL? {
        URL(string: address.contains("://") ? address : "https://\(address)")
    }

    var body: some View {
        HStack {
            Text(address)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if let url, url.scheme == "https" || url.scheme == "http" {
                Link(destination: url) {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.borderless)
                .help("Open in Browser")
                .accessibilityLabel("Open \(address)")
            }
        }
    }
}
