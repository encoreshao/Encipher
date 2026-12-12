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
            VStack(alignment: .leading, spacing: 18) {
                #if os(macOS)
                HStack(spacing: 8) {
                    Spacer()
                    Button("Edit") { isEditing = true }
                        .keyboardShortcut("e")
                        .help("Edit (⌘E)")
                    Menu {
                        ItemActions(item: item) { isConfirmingDelete = true }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("More")
                }
                .controlSize(.large)
                #endif
                HeroPass(item: item)

                let fields = CopyField.available(in: item)
                if !fields.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(fields, id: \.self) { field in
                            LargeCopyButton(item: item, field: field)
                        }
                    }
                }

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
                                verbatimLabel: entry.retiredAt.formatted(date: .abbreviated, time: .shortened),
                                value: entry.password,
                                isSecret: true
                            )
                        }
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
                Text("Created \(item.createdAt.formatted(date: .abbreviated, time: .omitted)) · Modified \(item.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(pageBackground)
        .navigationTitle(item.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        .toolbar {
            ToolbarItem {
                Button("Edit") { isEditing = true }
                    .keyboardShortcut("e")
            }
            ToolbarItem {
                Menu {
                    ItemActions(item: item) { isConfirmingDelete = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        #endif
        .confirmationDialog("Delete “\(item.title)”?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) {
                Task { error = await model.moveToTrash(id: item.id) }
            }
        } message: {
            Text("It moves to Recently Deleted and is removed for good after 30 days.")
        }
    }

    private var pageBackground: Color {
        #if os(iOS)
        Color(.systemGroupedBackground)
        #else
        Color(.windowBackgroundColor)
        #endif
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
                if !login.password.isEmpty {
                    TileDivider()
                    StrengthRow(password: login.password)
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
        case .secureNote, .vault:
            EmptyView()
        case .unsupported:
            Label("This item needs a newer version of Encipher.", systemImage: "arrow.down.app")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !item.customFields.isEmpty {
            Tile(title: "Other Fields") {
                ForEach(Array(item.customFields.enumerated()), id: \.offset) { index, field in
                    if index > 0 { TileDivider() }
                    CopyRow(verbatimLabel: field.label, value: field.value, isSecret: field.isConcealed)
                }
            }
        }
    }
}

/// The item's pass, full size: what it is, where it signs in, its folder and its live code.
struct HeroPass: View {
    let item: VaultItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                ItemIcon(item: item, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                    Text(item.primaryHost ?? item.kind.name)
                        .font(.subheadline)
                        .opacity(0.75)
                }
                Spacer(minLength: 8)
                if let folder = item.folder {
                    Text(folder)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            Spacer(minLength: 16)
            HStack(alignment: .bottom) {
                if let username = item.username {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("User name")
                            .font(.caption2.weight(.semibold))
                            .textCase(.uppercase)
                            .opacity(0.65)
                        Text(username)
                            .font(.headline)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                if let totp = item.totp {
                    LiveCode(config: totp, size: 24)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(height: 200)
        .frame(maxWidth: .infinity)
        .background(CardBackground(tint: item.tint))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
    }
}

/// A quick strength estimate from length and character variety; generated passwords score high.
private struct StrengthRow: View {
    let password: String

    private var rating: (label: String, color: Color) {
        var pool = 0
        if password.contains(where: \.isLowercase) { pool += 26 }
        if password.contains(where: \.isUppercase) { pool += 26 }
        if password.contains(where: \.isNumber) { pool += 10 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { pool += 33 }
        let bits = Double(password.count) * log2(Double(max(pool, 2)))
        switch bits {
        case ..<40: return (String(localized: "Weak"), .red)
        case ..<64: return (String(localized: "Fair"), .orange)
        default: return (String(localized: "Strong"), .green)
        }
    }

    var body: some View {
        let rating = rating
        HStack {
            Text("Strength")
                .foregroundStyle(.secondary)
            Spacer()
            Text(rating.label)
                .fontWeight(.semibold)
                .foregroundStyle(rating.color)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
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
                Link("Open", destination: url)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityLabel("Open \(address)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
