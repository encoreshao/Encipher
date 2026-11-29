import EncipherModels
import EncipherUtilities
import SwiftUI

/// A soft rounded card that groups related fields on the item page and in the editor.
struct Tile<Content: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.05)))
        }
    }
}

/// A small caption above its value, with reveal and copy buttons on the right.
struct CopyRow: View {
    let label: Text
    let value: String
    var isSecret = false

    @State private var isRevealed = false

    init(label: LocalizedStringKey, value: String, isSecret: Bool = false) {
        self.label = Text(label)
        self.value = value
        self.isSecret = isSecret
    }

    init(verbatimLabel label: String, value: String, isSecret: Bool = false) {
        self.label = Text(verbatim: label)
        self.value = value
        self.isSecret = isSecret
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                label
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(isSecret && !isRevealed ? String(repeating: "•", count: 10) : value)
                    .font(isSecret ? .body.monospaced() : .body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if isSecret {
                RoundIconButton(systemImage: isRevealed ? "eye.slash" : "eye", title: isRevealed ? LocalizedStringKey("Hide") : LocalizedStringKey("Reveal")) {
                    isRevealed.toggle()
                }
            }
            CopyButton(value: value)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct RoundIconButton: View {
    let systemImage: String
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.12), in: Circle())
                .foregroundStyle(Color.accentColor)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Shows a checkmark briefly so it's clear the copy happened; the clipboard clears itself later.
struct CopyButton: View {
    let value: String
    @State private var didCopy = false

    var body: some View {
        RoundIconButton(systemImage: didCopy ? "checkmark" : "doc.on.doc", title: "Copy") {
            Clipboard.copySecret(value)
            didCopy = true
        }
        .contentTransition(.symbolEffect(.replace))
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

struct TOTPRow: View {
    let config: TOTPConfig

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = (try? TOTP.code(for: config, at: context.date)) ?? "------"
            let remaining = TOTP.secondsRemaining(for: config, at: context.date)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("One-Time Code")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Self.grouped(code))
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(remaining <= 5 ? .red : .primary)
                        .accessibilityIdentifier("totp.code")
                }
                Spacer(minLength: 0)
                CountdownRing(remaining: remaining, period: config.period)
                CopyButton(value: code)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    static func grouped(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}

private struct CountdownRing: View {
    let remaining: Int
    let period: Int

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            Circle()
                .trim(from: 0, to: Double(remaining) / Double(max(period, 1)))
                .stroke(remaining <= 5 ? Color.red : Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: remaining)
            Text("\(remaining)")
                .font(.caption2.monospacedDigit())
        }
        .frame(width: 28, height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(remaining) seconds remaining")
    }
}

/// A hairline between rows inside a tile.
struct TileDivider: View {
    var body: some View {
        Divider().padding(.leading, 16)
    }
}
