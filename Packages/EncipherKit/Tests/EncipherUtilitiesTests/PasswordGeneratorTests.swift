import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct PasswordGeneratorTests {
    @Test func defaultPasswordHasRequestedLengthAndEverySet() throws {
        for _ in 0..<200 {
            let password = try PasswordGenerator.characters(CharacterOptions()).value
            let hasEverySet = password.contains(where: \.isLowercase)
                && password.contains(where: \.isUppercase)
                && password.contains(where: \.isNumber)
                && password.contains(where: { PasswordGenerator.symbolSet.contains($0) })
            #expect(password.count == 20)
            #expect(hasEverySet)
        }
    }

    @Test func excludesAmbiguousCharacters() throws {
        let options = CharacterOptions(length: 64, excludeAmbiguous: true)
        for _ in 0..<200 {
            let password = try PasswordGenerator.characters(options).value
            let hasAmbiguous = password.contains(where: { PasswordGenerator.ambiguous.contains($0) })
            #expect(!hasAmbiguous)
        }
    }

    @Test func singleSetAndEntropy() throws {
        let result = try PasswordGenerator.characters(
            CharacterOptions(length: 8, lowercase: false, uppercase: false, digits: true, symbols: false)
        )
        let allDigits = result.value.allSatisfy(\.isNumber)
        #expect(allDigits)
        #expect(abs(result.entropyBits - 8 * log2(10)) < 0.001)
    }

    @Test func rejectsInvalidOptions() {
        #expect(throws: PasswordGeneratorError.noCharacterSets) {
            try PasswordGenerator.characters(CharacterOptions(lowercase: false, uppercase: false, digits: false, symbols: false))
        }
        #expect(throws: PasswordGeneratorError.invalidLength(7)) { try PasswordGenerator.characters(CharacterOptions(length: 7)) }
        #expect(throws: PasswordGeneratorError.invalidLength(129)) { try PasswordGenerator.characters(CharacterOptions(length: 129)) }
    }

    @Test func producesNoDuplicates() throws {
        let passwords = try (0..<1000).map { _ in try PasswordGenerator.characters(CharacterOptions()).value }
        #expect(Set(passwords).count == 1000)
    }

    @Test func uniformSamplingHasNoVisibleBias() throws {
        var counts = [Int](repeating: 0, count: 6)
        for _ in 0..<60_000 {
            counts[try PasswordGenerator.uniform(below: 6)] += 1
        }
        // Expected 10,000 each; σ ≈ 91, so ±500 is > 5σ.
        #expect(counts.allSatisfy { abs($0 - 10_000) < 500 })
    }

    @Test func bundledWordlistIsComplete() throws {
        let words = try PasswordGenerator.wordlist()
        #expect(words.count == 7776)
        #expect(Set(words).count == 7776)
        #expect(words.first == "abacus")
    }

    @Test func passphraseUsesWordlistWords() throws {
        let words = Set(try PasswordGenerator.wordlist())
        let result = try PasswordGenerator.passphrase(PassphraseOptions(separator: " "))
        let parts = result.value.split(separator: " ").map(String.init)
        #expect(parts.count == 5)
        let allFromWordlist = parts.allSatisfy { words.contains($0) }
        #expect(allFromWordlist)
        #expect(abs(result.entropyBits - 5 * log2(7776)) < 0.001)
    }

    @Test func passphraseOptions() throws {
        let result = try PasswordGenerator.passphrase(
            PassphraseOptions(wordCount: 6, separator: " ", capitalize: true, includeNumber: true)
        )
        let parts = result.value.split(separator: " ")
        #expect(parts.count == 6)
        let allCapitalized = parts.allSatisfy { $0.first?.isUppercase == true }
        #expect(allCapitalized)
        #expect(result.value.filter(\.isNumber).count == 1)
        #expect(result.entropyBits > 6 * log2(7776))
        #expect(throws: PasswordGeneratorError.invalidWordCount(2)) {
            try PasswordGenerator.passphrase(PassphraseOptions(wordCount: 2))
        }
    }
}
