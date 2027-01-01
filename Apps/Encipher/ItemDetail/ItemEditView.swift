import EncipherModels
import EncipherUtilities
import SwiftUI

/// Shown in place of the item's page (or in the detail pane for a new item), not as a sheet.
/// Creates logins and secure notes; for other item types only the title, other fields and notes are editable for now.
struct ItemEditView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case login = "Login"
        case secureNote = "Secure Note"
        case other = "Other"

        var id: Self { self }

        var title: String {
            switch self {
            case .login: String(localized: "Login")
            case .secureNote: String(localized: "Secure Note")
            case .other: String(localized: "Other")
            }
        }
    }

    /// Return moves to the next field, and the form scrolls it into view above the keyboard.
    private enum Field: Hashable {
        case title, username, password, website(Int), totp, customLabel(UUID), customValue(UUID), notes
    }

    private struct CustomFieldDraft: Identifiable {
        let id = UUID()
        var label: String
        var value: String
        var isConcealed: Bool
    }

    @Environment(AppModel.self) private var model
    @FocusState private var focusedField: Field?

    private let original: VaultItem?
    /// Called with the saved item's ID, or nil when the user cancels.
    private let onFinish: (VaultItem.ID?) -> Void
    private let originalTOTPInput: String
    @State private var kind: Kind
    @State private var title: String
    @State private var username: String
    @State private var password: String
    @State private var urls: [String]
    @State private var totpInput: String
    @State private var notes: String
    @State private var customFields: [CustomFieldDraft]
    @State private var revealedCustomFields: Set<UUID> = []
    @State private var folder: String?
    @State private var error: String?
    @State private var totpError: String?
    @State private var isPasswordRevealed = false
    @State private var isSaving = false

    init(item: VaultItem?, folder: String? = nil, onFinish: @escaping (VaultItem.ID?) -> Void) {
        original = item
        self.onFinish = onFinish
        var kind = Kind.login
        var username = ""
        var password = ""
        var urls = [""]
        var totp = ""
        switch item?.content {
        case .login(let login)?:
            username = login.username
            password = login.password
            urls = login.urls.map(\.value) + [""]
            totp = login.totp.map { Base32.encode($0.secret).trimmingCharacters(in: ["="]) } ?? ""
        case .secureNote?:
            kind = .secureNote
        case nil:
            break
        default:
            kind = .other
        }
        originalTOTPInput = totp
        _kind = State(initialValue: kind)
        _title = State(initialValue: item?.title ?? "")
        _username = State(initialValue: username)
        _password = State(initialValue: password)
        _urls = State(initialValue: urls)
        _totpInput = State(initialValue: totp)
        _notes = State(initialValue: item?.notes ?? "")
        _customFields = State(initialValue: (item?.customFields ?? []).map {
            CustomFieldDraft(label: $0.label, value: $0.value, isConcealed: $0.isConcealed)
        })
        _folder = State(initialValue: item?.folder ?? folder)
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                titleCard
                if original == nil {
                    Picker("Type", selection: $kind) {
                        Text(Kind.login.title).tag(Kind.login)
                        Text(Kind.secureNote.title).tag(Kind.secureNote)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if kind == .login {
                    loginFields
                }

                customFieldsTile

                Tile {
                    HStack {
                        Label("Folder", systemImage: "folder")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Folder", selection: $folder) {
                            Text("None").tag(String?.none)
                            ForEach(model.folders, id: \.self) { name in
                                Text(name).tag(Optional(name))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                Tile(title: "Notes") {
                    TextEditor(text: $notes)
                        .frame(minHeight: 110)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .focused($focusedField, equals: .notes)
                        .accessibilityIdentifier("item.notes")
                }
                .id(Field.notes)

                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focusedField) { _, field in
            guard let field else { return }
            withAnimation { proxy.scrollTo(field, anchor: .center) }
        }
        }
        .navigationTitle(original == nil ? LocalizedStringKey("New Item") : LocalizedStringKey("Edit Item"))
        // Leaving mid-edit would silently drop changes; Cancel and Save are the ways out.
        .navigationBarBackButtonHidden(true)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { onFinish(nil) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(!canSave)
            }
        }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button("Cancel") { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                (original == nil ? Text("New Item") : Text("Edit Item"))
                    .font(.headline)
                Spacer()
                Button("Save") { Task { await save() } }
                    .keyboardShortcut("s")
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
    }

    /// The item's card with the title typed straight onto it; its colour follows the website.
    private var titleCard: some View {
        ZStack(alignment: .bottomLeading) {
            CardBackground(tint: preview.tint)
            VStack(alignment: .leading, spacing: 10) {
                ItemIcon(item: preview, size: 40)
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.35)))
                Spacer(minLength: 0)
                TextField("Title", text: $title, prompt: Text("Title").foregroundStyle(.white.opacity(0.6)))
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .tint(.white)
                    .focused($focusedField, equals: .title)
                    .onSubmit { focusedField = kind == .login ? .username : .notes }
                    .accessibilityIdentifier("item.title")
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: preview.tint.opacity(0.3), radius: 14, y: 6)
        .animation(.easeInOut(duration: 0.3), value: preview.tint)
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !isSaving
    }

    /// Drives the card so it updates as the title and website are typed.
    private var preview: VaultItem {
        switch kind {
        case .login:
            VaultItem(title: title, content: .login(Login(username: "", password: "", urls: [LoginURL(urls.first ?? "")])))
        case .secureNote:
            VaultItem(title: title, content: .secureNote)
        case .other:
            original ?? VaultItem(title: title, content: .secureNote)
        }
    }

    @ViewBuilder
    private var loginFields: some View {
        Tile {
            FieldRow("Username") {
                TextField("Username", text: $username, prompt: Text("Username or email"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    #endif
                    .focused($focusedField, equals: .username)
                    .onSubmit { focusedField = .password }
                    .accessibilityIdentifier("item.username")
            }
            .id(Field.username)
            TileDivider()
            FieldRow("Password") {
                HStack(spacing: 8) {
                    Group {
                        if isPasswordRevealed {
                            TextField("Password", text: $password, prompt: Text("Required"))
                                .font(.body.monospaced())
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                        } else {
                            SecureField("Password", text: $password, prompt: Text("Required"))
                        }
                    }
                    .focused($focusedField, equals: .password)
                    .onSubmit { focusedField = .website(0) }
                    .accessibilityIdentifier("item.password")
                    RoundIconButton(
                        systemImage: isPasswordRevealed ? "eye.slash" : "eye",
                        title: isPasswordRevealed ? LocalizedStringKey("Hide Password") : LocalizedStringKey("Reveal Password")
                    ) {
                        isPasswordRevealed.toggle()
                    }
                    RoundIconButton(systemImage: "dice", title: "Generate Password") {
                        if let generated = try? PasswordGenerator.characters(CharacterOptions()).value {
                            password = generated
                            isPasswordRevealed = true
                            Task { await model.recordGeneratedPassword(generated) }
                        }
                    }
                }
            }
        }

        Tile(title: "Websites") {
            ForEach(urls.indices, id: \.self) { index in
                if index > 0 { TileDivider() }
                FieldRow("Website") {
                    TextField("Website", text: Binding(
                        get: { urls[index] },
                        set: { newValue in
                            urls[index] = newValue
                            if index == urls.count - 1 && !newValue.isEmpty {
                                urls.append("")
                            }
                        }
                    ), prompt: Text("example.com"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .focused($focusedField, equals: .website(index))
                    .onSubmit { focusedField = index + 1 < urls.count && !urls[index].isEmpty ? .website(index + 1) : .totp }
                    .accessibilityIdentifier("item.website.\(index)")
                }
                .id(Field.website(index))
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            Tile(title: "One-Time Code") {
                FieldRow("Setup Key") {
                    HStack(spacing: 8) {
                        TextField("Setup Key", text: $totpInput, prompt: Text("Setup key or otpauth:// link"))
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .focused($focusedField, equals: .totp)
                            .onSubmit { focusedField = .notes }
                            .accessibilityIdentifier("item.totp")
                        #if os(iOS)
                        ScanSetupCodeButton { useSetupLink($0) }
                        #else
                        ReadSetupCodeMenu { readSetupCode(fromImage: $0) }
                        #endif
                    }
                }
                .id(Field.totp)
            }
            #if os(macOS)
            .onDrop(of: [.image], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadDataRepresentation(for: .image) { data, _ in
                    Task { @MainActor in readSetupCode(fromImage: data ?? Data()) }
                }
                return true
            }
            #endif
            Group {
                if let totpError {
                    Text(totpError).foregroundStyle(.red)
                } else {
                    Text("Paste the setup key or link the website shows when you turn on two-factor authentication.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .padding(.horizontal, 4)
        }
    }

    private var customFieldsTile: some View {
        Tile(title: "Other Fields") {
            ForEach($customFields) { $field in
                customFieldRow($field)
                TileDivider()
            }
            Button {
                let draft = CustomFieldDraft(label: "", value: "", isConcealed: false)
                customFields.append(draft)
                focusedField = .customLabel(draft.id)
            } label: {
                Label("Add Field", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("item.addField")
        }
    }

    private func customFieldRow(_ field: Binding<CustomFieldDraft>) -> some View {
        let id = field.wrappedValue.id
        let isHidden = field.wrappedValue.isConcealed && !revealedCustomFields.contains(id)
        return HStack(spacing: 12) {
            TextField("Label", text: field.label, prompt: Text("Label"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
                .focused($focusedField, equals: .customLabel(id))
                .onSubmit { focusedField = .customValue(id) }
            Group {
                if isHidden {
                    SecureField("Value", text: field.value, prompt: Text("Value"))
                } else {
                    TextField("Value", text: field.value, prompt: Text("Value"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
            }
            .focused($focusedField, equals: .customValue(id))
            .onSubmit { focusedField = .notes }
            RoundIconButton(
                systemImage: field.wrappedValue.isConcealed ? "lock.fill" : "lock.open",
                title: field.wrappedValue.isConcealed ? LocalizedStringKey("Hidden Field") : LocalizedStringKey("Visible Field")
            ) {
                field.wrappedValue.isConcealed.toggle()
                revealedCustomFields.remove(id)
            }
            Button {
                customFields.removeAll { $0.id == id }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help("Remove Field")
            .accessibilityLabel("Remove Field")
        }
        .labelsHidden()
        .textFieldStyle(.plain)
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .id(Field.customValue(id))
    }

    private func save() async {
        let content: ItemContent
        switch kind {
        case .login:
            let totp: TOTPConfig?
            do {
                totp = try parsedTOTP()
                totpError = nil
            } catch {
                totpError = String(localized: "That one-time code setup key isn't valid.")
                return
            }
            let existingURLs: [LoginURL]
            if case .login(let login)? = original?.content {
                existingURLs = login.urls
            } else {
                existingURLs = []
            }
            let loginURLs = urls
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { value in existingURLs.first { $0.value == value } ?? LoginURL(value) }
            content = .login(Login(username: username, password: password, urls: loginURLs, totp: totp))
        case .secureNote:
            content = .secureNote
        case .other:
            guard let original else { return }
            content = original.content
        }

        var item = original ?? VaultItem(title: title, content: content)
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.content = content
        item.notes = notes
        item.customFields = customFields.compactMap { draft in
            let label = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty || !draft.value.isEmpty else { return nil }
            return CustomField(label: label.isEmpty ? String(localized: "Field") : label, value: draft.value, isConcealed: draft.isConcealed)
        }
        item.folder = folder

        isSaving = true
        error = await model.save(item)
        isSaving = false
        if error == nil {
            onFinish(item.id)
        }
    }

    private func useSetupLink(_ link: String) {
        totpInput = link
        totpError = nil
    }

    #if os(macOS)
    private func readSetupCode(fromImage data: Data) {
        let texts = QRCodeReader.texts(inImage: data)
        if let link = SetupCode.link(in: texts) {
            useSetupLink(link)
        } else {
            totpError = texts.isEmpty ? SetupCode.notFound : SetupCode.notASetupCode
        }
    }
    #endif

    private func parsedTOTP() throws -> TOTPConfig? {
        let input = totpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return nil }
        if input == originalTOTPInput, case .login(let login)? = original?.content {
            return login.totp
        }
        if input.lowercased().hasPrefix("otpauth://") {
            return try OTPAuthURI(input).config
        }
        guard let secret = Base32.decode(input), !secret.isEmpty else { throw TOTPError.invalidConfig }
        return TOTPConfig(secret: secret)
    }
}

/// A fixed-width label with a left-aligned field inside a tile.
private struct FieldRow<Field: View>: View {
    let label: LocalizedStringKey
    let field: Field

    init(_ label: LocalizedStringKey, @ViewBuilder field: () -> Field) {
        self.label = label
        self.field = field()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            field
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }
}
