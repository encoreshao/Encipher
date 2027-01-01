import Foundation

/// Estimates how hard a password is to guess: the cheapest way to build it from common passwords,
/// dictionary words, repeats, sequences, keyboard runs, years and single characters.
public enum PasswordStrength {
    /// Below this a saved password counts as weak.
    public static let weakBits = 50.0
    /// The least allowed for a master or backup password, whose key derivation makes every guess slow.
    /// Three random words pass.
    public static let minimumMasterBits = 35.0

    private static let maximumLength = 128
    private static let longestWord = 24

    public static func bits(of password: String) -> Double {
        let original = Array(password.precomposedStringWithCanonicalMapping.prefix(maximumLength))
        guard !original.isEmpty else { return 0 }
        let lower = original.map { Character(String($0.lowercased().first ?? $0)) }
        let plain = lower.map { substitutions[$0] ?? $0 }
        let perCharacter = log2(Double(alphabetSize(original)))

        var best = [0.0]
        for end in 1...original.count {
            var cheapest = best[end - 1] + perCharacter
            for start in max(0, end - longestWord)..<end where end - start >= 3 {
                if let cost = wordBits(original[start..<end], lower[start..<end], plain[start..<end]) {
                    cheapest = min(cheapest, best[start] + cost)
                }
            }
            for start in 0..<end where end - start >= 3 {
                if let cost = patternBits(lower[start..<end], perCharacter: perCharacter) {
                    cheapest = min(cheapest, best[start] + cost)
                }
            }
            best.append(cheapest)
        }
        return best[original.count]
    }

    private static func alphabetSize(_ password: [Character]) -> Int {
        var size = 0
        if password.contains(where: \.isLowercase) { size += 26 }
        if password.contains(where: \.isUppercase) { size += 26 }
        if password.contains(where: \.isNumber) { size += 10 }
        if password.contains(where: { $0.isLetter && !$0.isLowercase && !$0.isUppercase }) { size += 2000 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { size += 33 }
        return size
    }

    // MARK: Words

    private static let substitutions: [Character: Character] = [
        "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i",
    ]

    private static func wordBits(_ original: ArraySlice<Character>, _ lower: ArraySlice<Character>, _ plain: ArraySlice<Character>) -> Double? {
        let capitals = original.contains(where: \.isUppercase) ? 1.0 : 0
        if let bits = dictionary[String(lower)] { return bits + capitals }
        return dictionary[String(plain)].map { $0 + capitals + 2 }
    }

    private static let dictionary: [String: Double] = {
        var words: [String: Double] = [:]
        let list = (try? PasswordGenerator.wordlist()) ?? []
        for word in list { words[word] = log2(Double(list.count)) }
        if let url = Bundle.module.url(forResource: "common_passwords", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for (rank, word) in text.split(whereSeparator: \.isNewline).enumerated() {
                words[String(word)] = min(words[String(word)] ?? .infinity, log2(Double(rank + 2)))
            }
        }
        return words
    }()

    // MARK: Patterns

    private static let keyboardRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm", "1234567890", "qazwsxedcrfvtgbyhnujmikolp"]
    private static let keyboardRuns = keyboardRows + keyboardRows.map { String($0.reversed()) }

    private static func patternBits(_ slice: ArraySlice<Character>, perCharacter: Double) -> Double? {
        let characters = Array(slice)
        let count = characters.count
        let lengthBits = log2(Double(count))
        if let unit = repeatedUnit(characters) { return Double(unit) * perCharacter + lengthBits }

        let codes = characters.compactMap { $0.isASCII ? $0.asciiValue.map(Int.init) : nil }
        if codes.count == count, characters.allSatisfy({ $0.isLetter || $0.isNumber }) {
            let step = codes[1] - codes[0]
            if abs(step) == 1, zip(codes, codes.dropFirst()).allSatisfy({ $1 - $0 == step }) { return 4 + lengthBits }
        }
        if count <= 26, keyboardRuns.contains(where: { $0.contains(String(characters)) }) { return 6 + lengthBits }
        if count == 4, let year = Int(String(characters)), (1900...2050).contains(year) { return log2(150) }
        return nil
    }

    /// The length of the shortest part that, repeated, makes up the whole slice.
    private static func repeatedUnit(_ characters: [Character]) -> Int? {
        (1...max(1, characters.count / 2)).first { unit in
            characters.count.isMultiple(of: unit) && characters.indices.dropFirst(unit).allSatisfy { characters[$0] == characters[$0 - unit] }
        }
    }
}
