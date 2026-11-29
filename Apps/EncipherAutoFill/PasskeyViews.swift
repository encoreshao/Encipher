import EncipherModels
import SwiftUI

struct PasskeyListView: View {
    let model: AutoFillModel

    var body: some View {
        List {
            if model.passkeys.isEmpty {
                ContentUnavailableView(
                    "No Passkeys",
                    systemImage: "person.badge.key",
                    description: Text("Encipher has no passkey for \(model.siteName).")
                )
            } else {
                Section("Passkeys for \(model.siteName)") {
                    ForEach(model.passkeys) { item in
                        Button {
                            model.select(item)
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(item.title)
                                    if case .passkey(let passkey) = item.content {
                                        Text(passkey.username)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: "person.badge.key")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Choose a Passkey")
    }
}

struct PasskeyRegistrationView: View {
    let model: AutoFillModel
    let request: AutoFillModel.PasskeyRegistrationRequest

    @State private var error: String?
    @State private var isSaving = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Save a Passkey?")
                .font(.title2.bold())
            Text("Encipher will create a passkey for **\(request.userName)** on **\(request.relyingPartyID)** and sync it to your other devices.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)

            if model.registrationReplacesExisting {
                Label("This replaces the passkey you already have for this account.", systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button {
                Task {
                    isSaving = true
                    error = await model.savePasskey(request)
                    isSaving = false
                }
            } label: {
                if isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    model.registrationReplacesExisting ? Text("Replace Passkey") : Text("Save Passkey")
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isSaving)
        }
        .padding(32)
    }
}
