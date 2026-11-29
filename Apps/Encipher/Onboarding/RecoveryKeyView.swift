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
        AuthLayout(
            title: "Your Recovery Key",
            message: "If you forget your master password, this key is the only way back into your vault. Write it down and keep it somewhere safe. It won't be shown again."
        ) {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    ForEach(Array(keyRows.enumerated()), id: \.offset) { _, row in
                        Text(row)
                    }
                }
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.vertical, 18)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(recoveryKey)

                Toggle("I've written down my recovery key", isOn: $isConfirmed)

                Button {
                    onDone()
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!isConfirmed)
            }
        }
    }
}
