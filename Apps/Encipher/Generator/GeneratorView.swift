import EncipherUtilities
import SwiftUI

struct GeneratorView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case characters = "Password"
        case passphrase = "Passphrase"

        var id: Self { self }
    }

    /// When set, a "Use" button hands the generated value back (e.g. to the item editor).
    var onUse: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.characters
    @State private var characters = CharacterOptions()
    @State private var passphrase = PassphraseOptions()
    @State private var result: GeneratedPassword?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text(result?.value ?? " ")
                    .font(.title3.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let result {
                    Text("About \(Int(result.entropyBits)) bits of strength")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Regenerate", systemImage: "arrow.clockwise", action: generate)
                    Spacer()
                    Button("Copy", systemImage: "doc.on.doc") {
                        if let value = result?.value { Clipboard.copySecret(value) }
                    }
                }
                .buttonStyle(.borderless)
            }

            Picker("Type", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch mode {
            case .characters:
                Section {
                    Stepper("Length: \(characters.length)", value: $characters.length, in: CharacterOptions.lengthRange)
                    Toggle("Lowercase (a–z)", isOn: $characters.lowercase)
                    Toggle("Uppercase (A–Z)", isOn: $characters.uppercase)
                    Toggle("Digits (0–9)", isOn: $characters.digits)
                    Toggle("Symbols (!@#…)", isOn: $characters.symbols)
                    Toggle("Avoid look-alike characters", isOn: $characters.excludeAmbiguous)
                }
            case .passphrase:
                Section {
                    Stepper("Words: \(passphrase.wordCount)", value: $passphrase.wordCount, in: PassphraseOptions.wordCountRange)
                    Picker("Separator", selection: $passphrase.separator) {
                        Text("Hyphen").tag("-")
                        Text("Space").tag(" ")
                        Text("Period").tag(".")
                        Text("Underscore").tag("_")
                    }
                    Toggle("Capitalize words", isOn: $passphrase.capitalize)
                    Toggle("Include a number", isOn: $passphrase.includeNumber)
                }
            }

            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Generator")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(onUse == nil ? "Done" : "Cancel") { dismiss() }
            }
            if let onUse {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let value = result?.value { onUse(value) }
                        dismiss()
                    }
                    .disabled(result == nil)
                }
            }
        }
        .onAppear(perform: generate)
        .onChange(of: mode) { generate() }
        .onChange(of: characters) { generate() }
        .onChange(of: passphrase) { generate() }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 460)
        #endif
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
            error = "Turn on at least one character type."
        } catch {
            result = nil
            self.error = error.localizedDescription
        }
    }
}
