import EncipherUtilities
import SwiftUI

/// Create a login for the requesting site without leaving the page; it's filled right away.
struct NewLoginView: View {
    let model: AutoFillModel

    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = (try? PasswordGenerator.characters(CharacterOptions()).value) ?? ""
    @State private var error: String?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username or email", text: $username)
                        .autocorrectionDisabled()
                    HStack {
                        TextField("Password", text: $password)
                            .font(.body.monospaced())
                            .autocorrectionDisabled()
                        Button {
                            password = (try? PasswordGenerator.characters(CharacterOptions()).value) ?? password
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Generate another password")
                    }
                } header: {
                    Text(model.siteName)
                } footer: {
                    Text("Saved to your vault and filled in now.")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Login")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save & Fill") {
                        Task {
                            isSaving = true
                            error = await model.createLogin(username: username, password: password)
                            isSaving = false
                        }
                    }
                    .disabled(password.isEmpty || isSaving)
                }
            }
        }
    }
}
