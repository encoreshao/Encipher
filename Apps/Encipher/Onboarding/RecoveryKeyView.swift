import SwiftUI

/// Deliberately not selectable or copyable: the key should be written down or printed,
/// not left on the clipboard or in a notes app.
struct RecoveryKeyView: View {
    let recoveryKey: String
    let onDone: () -> Void

    @State private var isConfirmed = false

    private var keyRows: [String] {
        let groups = recoveryKey.split(separator: "-").map(String.init)
        return stride(from: 0, to: groups.count, by: 4).map {
            groups[$0..<min($0 + 4, groups.count)].joined(separator: "-")
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "key.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Your Recovery Key")
                .font(.title2.bold())
            Text("If you forget your master password, this key is the only way back into your vault. Write it down and keep it somewhere safe. It won't be shown again.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                ForEach(Array(keyRows.enumerated()), id: \.offset) { _, row in
                    Text(row)
                }
            }
            .font(.system(.title3, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding()
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(recoveryKey)

            Toggle("I've written down my recovery key", isOn: $isConfirmed)

            Button("Continue", action: onDone)
                .buttonStyle(.borderedProminent)
                .disabled(!isConfirmed)
        }
        .padding(32)
        .frame(maxWidth: 560)
    }
}
