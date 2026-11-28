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
            content

            if !item.notes.isEmpty {
                Section("Notes") {
                    Text(item.notes)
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
                LabeledContent("Modified", value: item.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Created", value: item.createdAt.formatted(date: .abbreviated, time: .shortened))
            }

            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(item.title)
        .toolbar {
            ToolbarItem {
                Button("Edit") { isEditing = true }
                    .keyboardShortcut("e")
            }
            ToolbarItem {
                Button(role: .destructive) {
                    isConfirmingDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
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
                        Text(url.value)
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
