import EncipherUtilities
import SwiftUI

struct GeneratorView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case characters = "Password"
        case passphrase = "Passphrase"

        var id: Self { self }

        var title: String {
            switch self {
            case .characters: String(localized: "Password")
            case .passphrase: String(localized: "Passphrase")
            }
        }
    }

    @State private var mode = Mode.characters
    @State private var characters = CharacterOptions()
    @State private var passphrase = PassphraseOptions()
    @State private var result: GeneratedPassword?
    @State private var error: String?
    @Environment(AppModel.self) private var model
    @State private var history = GeneratorHistory()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                resultCard

                Picker("Type", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Tile {
                    switch mode {
                    case .characters:
                        option { Stepper("Length: \(characters.length)", value: $characters.length, in: CharacterOptions.lengthRange) }
                        TileDivider()
                        option { Toggle("Lowercase (a–z)", isOn: $characters.lowercase) }
                        TileDivider()
                        option { Toggle("Uppercase (A–Z)", isOn: $characters.uppercase) }
                        TileDivider()
                        option { Toggle("Digits (0–9)", isOn: $characters.digits) }
                        TileDivider()
                        option { Toggle("Symbols (!@#…)", isOn: $characters.symbols) }
                        TileDivider()
                        option { Toggle("Avoid look-alike characters", isOn: $characters.excludeAmbiguous) }
                    case .passphrase:
                        option { Stepper("Words: \(passphrase.wordCount)", value: $passphrase.wordCount, in: PassphraseOptions.wordCountRange) }
                        TileDivider()
                        option {
                            Picker("Separator", selection: $passphrase.separator) {
                                Text("Hyphen").tag("-")
                                Text("Space").tag(" ")
                                Text("Period").tag(".")
                                Text("Underscore").tag("_")
                            }
                        }
                        TileDivider()
                        option { Toggle("Capitalize words", isOn: $passphrase.capitalize) }
                        TileDivider()
                        option { Toggle("Include a number", isOn: $passphrase.includeNumber) }
                    }
                }

                if !history.entries.isEmpty {
                    Tile(title: "History") {
                        ForEach(Array(history.entries.enumerated()), id: \.element.value) { index, entry in
                            if index > 0 { TileDivider() }
                            CopyRow(
                                verbatimLabel: entry.createdAt.formatted(date: .abbreviated, time: .shortened),
                                value: entry.value,
                                isSecret: true
                            )
                        }
                    }
                    HStack {
                        Text("Passwords you copy here or generate for an item appear here, on this device only.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear History", role: .destructive) {
                            model.clearGeneratorHistory()
                            history = GeneratorHistory()
                        }
                        .font(.caption)
                    }
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Generator")
        .onAppear(perform: generate)
        .task { history = await model.generatorHistory() }
        .onChange(of: mode) { generate() }
        .onChange(of: characters) { generate() }
        .onChange(of: passphrase) { generate() }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(result?.value ?? " ")
                .font(.system(.title2, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.numericText())
            if let result {
                StrengthBar(bits: result.entropyBits)
            }
            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy) { generate() }
                } label: {
                    Label("Regenerate", systemImage: "arrow.clockwise")
                }
                Button {
                    if let value = result?.value {
                        Clipboard.copySecret(value)
                        Task { history = await model.recordGeneratedPassword(value) }
                    }
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .labelStyle(CapsuleLabelStyle())
        }
        .foregroundStyle(.white)
        .padding(20)
        .background(
            LinearGradient(colors: [BrandMark.indigo, BrandMark.teal], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
        .shadow(color: BrandMark.indigo.opacity(0.3), radius: 16, y: 8)
    }

    private func option<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
    }

    private func generate() {
        do {
            result = switch mode {
            case .characters: try PasswordGenerator.characters(characters)
            case .passphrase: try PasswordGenerator.passphrase(passphrase)
            }
            error = nil
        } catch PasswordGeneratorError.noCharacterSets {
            result = nil
            error = String(localized: "Turn on at least one character type.")
        } catch {
            result = nil
            self.error = error.localizedDescription
        }
    }
}

private struct StrengthBar: View {
    let bits: Double

    private var level: (label: String, fraction: Double) {
        switch bits {
        case ..<50: (String(localized: "Weak"), 0.25)
        case ..<80: (String(localized: "Fair"), 0.5)
        case ..<110: (String(localized: "Strong"), 0.8)
        default: (String(localized: "Very strong"), 1)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(BrandMark.amber).frame(width: proxy.size.width * level.fraction)
                }
            }
            .frame(height: 6)
            Text("\(level.label) · about \(Int(bits)) bits")
                .font(.caption)
                .opacity(0.85)
        }
        .animation(.snappy, value: level.fraction)
    }
}

private struct CapsuleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(.white.opacity(0.22), in: Capsule())
    }
}
