import EncipherModels
import EncipherUtilities
import SwiftUI

/// Shown in place of the item's page (or in the detail pane for a new item), not as a sheet.
/// Creates logins and secure notes; for other item types only the title and notes are editable for now.
struct ItemEditView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case login = "Login"
        case secureNote = "Secure Note"
        case other = "Other"

        var id: Self { self }
    }

    @Environment(AppModel.self) private var model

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
    @State private var error: String?
    @State private var isPasswordRevealed = false
    @State private var isSaving = false

    init(item: VaultItem?, onFinish: @escaping (VaultItem.ID?) -> Void) {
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
    }

    var body: some View {
        Form {
            if original == nil {
                Picker("Type", selection: $kind) {
                    Text(Kind.login.rawValue).tag(Kind.login)
                    Text(Kind.secureNote.rawValue).tag(Kind.secureNote)
                }
                .pickerStyle(.segmented)
            }

            Section {
                TextField("Title", text: $title)
                    .accessibilityIdentifier("item.title")
            }

            if kind == .login {
                loginFields
            }

            Section("Notes") {
                TextEditor(text: $notes)
                    .frame(minHeight: 80)
                    .accessibilityIdentifier("item.notes")
            }

            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(original == nil ? "New Item" : "Edit Item")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // Leaving mid-edit would silently drop changes; Cancel and Save are the ways out.
        .navigationBarBackButtonHidden(true)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .keyboardShortcut("s")
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
            }
        }
    }

    @ViewBuilder
    private var loginFields: some View {
        Section {
            TextField("Username or email", text: $username)
                .autocorrectionDisabled()
                .accessibilityIdentifier("item.username")
            HStack {
                Group {
                    if isPasswordRevealed {
                        TextField("Password", text: $password)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                    } else {
                        SecureField("Password", text: $password)
                    }
                }
                .accessibilityIdentifier("item.password")
                Button {
                    isPasswordRevealed.toggle()
                } label: {
                    Image(systemName: isPasswordRevealed ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help(isPasswordRevealed ? "Hide" : "Reveal")
                .accessibilityLabel(isPasswordRevealed ? "Hide Password" : "Reveal Password")
                Button {
                    if let generated = try? PasswordGenerator.characters(CharacterOptions()).value {
                        password = generated
                        isPasswordRevealed = true
                    }
                } label: {
                    Image(systemName: "dice")
                }
                .buttonStyle(.borderless)
                .help("Generate a strong password")
                .accessibilityLabel("Generate Password")
            }
        }

        Section("Websites") {
            ForEach(urls.indices, id: \.self) { index in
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
                .accessibilityIdentifier("item.website.\(index)")
            }
        }

        Section {
            TextField("Setup Key", text: $totpInput, prompt: Text("Setup key or otpauth:// link"))
                #if os(iOS)
                .font(.body.monospaced())
                #endif
                .autocorrectionDisabled()
                .accessibilityIdentifier("item.totp")
        } header: {
            Text("One-Time Code")
        } footer: {
            Text("Paste the setup key or link the website shows when you turn on two-factor authentication.")
        }
    }

    private func save() async {
        let content: ItemContent
        switch kind {
        case .login:
            let totp: TOTPConfig?
            do {
                totp = try parsedTOTP()
            } catch {
                self.error = "That one-time code setup key isn't valid."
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

        isSaving = true
        error = await model.save(item)
        isSaving = false
        if error == nil {
            onFinish(item.id)
        }
    }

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
