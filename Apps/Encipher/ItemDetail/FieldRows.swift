import EncipherModels
import EncipherUtilities
import SwiftUI

struct CopyRow: View {
    let label: String
    let value: String
    var isSecret = false

    @State private var isRevealed = false

    var body: some View {
        LabeledContent(label) {
            HStack {
                Text(isSecret && !isRevealed ? String(repeating: "•", count: 10) : value)
                    .font(isSecret ? .body.monospaced() : .body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isSecret {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(isRevealed ? "Hide" : "Reveal")
                    .accessibilityLabel(isRevealed ? "Hide" : "Reveal")
                }
                CopyButton(value: value)
            }
        }
    }
}

/// Shows a checkmark briefly so it's clear the copy happened; the clipboard clears itself later.
struct CopyButton: View {
    let value: String
    @State private var didCopy = false

    var body: some View {
        Button {
            Clipboard.copySecret(value)
            didCopy = true
        } label: {
            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .help("Copy (cleared from the clipboard after 30 seconds)")
        .accessibilityLabel("Copy")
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
            LabeledContent("One-Time Code") {
                HStack {
                    Text(Self.grouped(code))
                        .font(.title3.monospacedDigit())
                        .accessibilityIdentifier("totp.code")
                    CountdownRing(remaining: remaining, period: config.period)
                    CopyButton(value: code)
                }
            }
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
                .stroke(remaining <= 5 ? Color.red : Color.accentColor, lineWidth: 3)
                .rotationEffect(.degrees(-90))
            Text("\(remaining)")
                .font(.caption2.monospacedDigit())
        }
        .frame(width: 26, height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(remaining) seconds remaining")
    }
}
