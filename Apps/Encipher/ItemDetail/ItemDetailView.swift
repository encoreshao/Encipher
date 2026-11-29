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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HeroCard(item: item)
                content
                if !item.notes.isEmpty {
                    Tile(title: "Notes") {
                        Text(item.notes)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
                if !item.passwordHistory.isEmpty {
                    Tile(title: "Password History") {
                        ForEach(Array(item.passwordHistory.reversed().enumerated()), id: \.offset) { index, entry in
                            if index > 0 { TileDivider() }
                            CopyRow(
                                label: entry.retiredAt.formatted(date: .abbreviated, time: .shortened),
                                value: entry.password,
                                isSecret: true
                            )
                        }
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
                Text("Created \(item.createdAt.formatted(date: .abbreviated, time: .shortened)) · Modified \(item.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(item.title)
        #if os(iOS)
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

    @ViewBuilder
    private var content: some View {
        switch item.content {
        case .login(let login):
            Tile {
                if !login.username.isEmpty {
                    CopyRow(label: "Username", value: login.username)
                    TileDivider()
                }
                CopyRow(label: "Password", value: login.password, isSecret: true)
                if let totp = login.totp {
                    TileDivider()
                    TOTPRow(config: totp)
                }
            }
            if !login.urls.isEmpty {
                Tile(title: "Websites") {
                    ForEach(Array(login.urls.enumerated()), id: \.offset) { index, url in
                        if index > 0 { TileDivider() }
                        WebsiteRow(address: url.value)
                    }
                }
            }
        case .passkey(let passkey):
            Tile {
                CopyRow(label: "Website", value: passkey.relyingPartyID)
                TileDivider()
                CopyRow(label: "Username", value: passkey.username)
            }
        case .card(let card):
            Tile {
                CopyRow(label: "Cardholder", value: card.cardholderName)
                TileDivider()
                CopyRow(label: "Number", value: card.number, isSecret: true)
                if let month = card.expiryMonth, let year = card.expiryYear {
                    TileDivider()
                    CopyRow(label: "Expires", value: String(format: "%02d/%d", month, year))
                }
                if !card.securityCode.isEmpty {
                    TileDivider()
                    CopyRow(label: "Security Code", value: card.securityCode, isSecret: true)
                }
            }
        case .identity(let identity):
            Tile {
                CopyRow(label: "Name", value: identity.fullName)
                if !identity.email.isEmpty { TileDivider(); CopyRow(label: "Email", value: identity.email) }
                if !identity.phone.isEmpty { TileDivider(); CopyRow(label: "Phone", value: identity.phone) }
                if !identity.address.isEmpty { TileDivider(); CopyRow(label: "Address", value: identity.address) }
            }
        case .secureNote:
            EmptyView()
        }

        if !item.customFields.isEmpty {
            Tile(title: "Other Fields") {
                ForEach(Array(item.customFields.enumerated()), id: \.offset) { index, field in
                    if index > 0 { TileDivider() }
                    CopyRow(label: field.label, value: field.value, isSecret: field.isConcealed)
                }
            }
        }
    }
}

/// The item's card, enlarged: the same colours as on the home grid so it's recognisable.
struct HeroCard: View {
    let item: VaultItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // The watermark is an overlay so its large glyph can't grow the card.
            CardBackground(tint: item.tint)
                .overlay(alignment: .bottomTrailing) {
                    Group {
                        if let initial = item.initial {
                            Text(initial).font(.system(size: 200, weight: .black, design: .rounded))
                        } else {
                            Image(systemName: item.kind.symbol).font(.system(size: 130, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white.opacity(0.1))
                    .offset(x: 20, y: 60)
                    .accessibilityHidden(true)
                }

            VStack(alignment: .leading, spacing: 6) {
                ItemIcon(item: item, size: 44)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.35)))
                Spacer(minLength: 0)
                Text(item.title)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(item.primaryHost ?? item.kind.name)
                    if let folder = item.folder {
                        Label(folder, systemImage: "folder.fill")
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.2), in: Capsule())
                    }
                }
                .font(.subheadline.weight(.medium))
                .opacity(0.9)
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: item.tint.opacity(0.35), radius: 16, y: 8)
    }
}

private struct WebsiteRow: View {
    let address: String

    private var url: URL? {
        URL(string: address.contains("://") ? address : "https://\(address)")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
            Text(address)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let url, url.scheme == "https" || url.scheme == "http" {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Color.accentColor.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Open in Browser")
                .accessibilityLabel("Open \(address)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
