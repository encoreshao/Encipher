import SwiftUI

/// Returns nil on success or a message to show.
typealias UnlockAction = @MainActor (String) async -> String?

struct UnlockView: View {
    var title = "Encipher is Locked"
    let unlockWithPassword: UnlockAction
    let unlockWithRecoveryKey: UnlockAction

    @State private var useRecoveryKey = false
    @State private var secret = ""
    @State private var error: String?
    @State private var isWorking = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.bold())

            Group {
                if useRecoveryKey {
                    TextField("Recovery key", text: $secret)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                } else {
                    SecureField("Master password", text: $secret)
                }
            }
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onSubmit { Task { await submit() } }
            .frame(maxWidth: 360)

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await submit() }
            } label: {
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Unlock")
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(secret.isEmpty || isWorking)

            Button(useRecoveryKey ? "Use Master Password" : "Use Recovery Key") {
                useRecoveryKey.toggle()
                secret = ""
                error = nil
            }
            .buttonStyle(.borderless)
        }
        .padding(32)
        .onAppear { isFocused = true }
    }

    private func submit() async {
        guard !secret.isEmpty, !isWorking else { return }
        isWorking = true
        error = useRecoveryKey ? await unlockWithRecoveryKey(secret) : await unlockWithPassword(secret)
        isWorking = false
        if error == nil {
            secret = ""
        }
    }
}
