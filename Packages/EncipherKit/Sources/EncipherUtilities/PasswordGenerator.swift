import Foundation
import Security

public enum PasswordGeneratorError: Error, Equatable, Sendable {
    case noCharacterSets
    case invalidLength(Int)
    case invalidWordCount(Int)
    case wordlistUnavailable
    case randomGenerationFailed
}

public struct GeneratedPassword: Equatable, Sendable {
    public let value: String
    /// Approximate strength assuming the attacker knows the generator settings.
    public let entropyBits: Double
}

public struct CharacterOptions: Equatable, Sendable {
    public static let lengthRange = 8...128

    public var length: Int
    public var lowercase: Bool
    public var uppercase: Bool
    public var digits: Bool
    public var symbols: Bool
    /// Drops characters that are easy to misread when typed by hand (0 O o 1 l I |).
    public var excludeAmbiguous: Bool

    public init(length: Int = 20, lowercase: Bool = true, uppercase: Bool = true, digits: Bool = true,
                symbols: Bool = true, excludeAmbiguous: Bool = false) {
        self.length = length
        self.lowercase = lowercase
        self.uppercase = uppercase
        self.digits = digits
        self.symbols = symbols
        self.excludeAmbiguous = excludeAmbiguous
    }
}

public struct PassphraseOptions: Equatable, Sendable {
    public static let wordCountRange = 3...20

    public var wordCount: Int
    public var separator: String
    public var capitalize: Bool
    public var includeNumber: Bool

    public init(wordCount: Int = 5, separator: String = "-", capitalize: Bool = false, includeNumber: Bool = false) {
        self.wordCount = wordCount
        self.separator = separator
        self.capitalize = capitalize
        self.includeNumber = includeNumber
    }
}

public enum PasswordGenerator {
    static let lowercaseSet = Array("abcdefghijklmnopqrstuvwxyz")
    static let uppercaseSet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let digitSet = Array("0123456789")
    static let symbolSet = Array("!@#$%^&*()-_=+[]{};:,.<>?/~|")
    static let ambiguous = Set("0Oo1lI|")

    /// Includes at least one character from every enabled set.
    public static func characters(_ options: CharacterOptions) throws -> GeneratedPassword {
        guard CharacterOptions.lengthRange.contains(options.length) else {
            throw PasswordGeneratorError.invalidLength(options.length)
        }
        let sets = [
            (options.lowercase, lowercaseSet), (options.uppercase, uppercaseSet),
            (options.digits, digitSet), (options.symbols, symbolSet),
        ]
        .filter(\.0)
        .map { $0.1.filter { !options.excludeAmbiguous || !ambiguous.contains($0) } }
        guard !sets.isEmpty else { throw PasswordGeneratorError.noCharacterSets }

        let pool = sets.flatMap { $0 }
        var chars = try sets.map { try pick(from: $0) }
        while chars.count < options.length {
            chars.append(try pick(from: pool))
        }
        try shuffle(&chars)
        return GeneratedPassword(value: String(chars), entropyBits: Double(options.length) * log2(Double(pool.count)))
    }

    public static func passphrase(_ options: PassphraseOptions) throws -> GeneratedPassword {
        guard PassphraseOptions.wordCountRange.contains(options.wordCount) else {
            throw PasswordGeneratorError.invalidWordCount(options.wordCount)
        }
        let list = try wordlist()
        var words = try (0..<options.wordCount).map { _ in try pick(from: list) }
        if options.capitalize {
            words = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        }
        var entropy = Double(options.wordCount) * log2(Double(list.count))
        if options.includeNumber {
            let index = try uniform(below: words.count)
            words[index] += String(try uniform(below: 10))
            entropy += log2(10) + log2(Double(words.count))
        }
        return GeneratedPassword(value: words.joined(separator: options.separator), entropyBits: entropy)
    }

    public static func wordlist() throws -> [String] {
        guard let words = cachedWordlist else { throw PasswordGeneratorError.wordlistUnavailable }
        return words
    }

    private static let cachedWordlist: [String]? = {
        guard let url = Bundle.module.url(forResource: "eff_large_wordlist", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let words = text.split(whereSeparator: \.isNewline).map(String.init)
        return words.count == 7776 ? words : nil
    }()

    private static func pick<T>(from array: [T]) throws -> T {
        array[try uniform(below: array.count)]
    }

    private static func shuffle<T>(_ array: inout [T]) throws {
        guard array.count > 1 else { return }
        for i in stride(from: array.count - 1, to: 0, by: -1) {
            array.swapAt(i, try uniform(below: i + 1))
        }
    }

    /// Uniform in 0..<bound using rejection sampling, so there is no modulo bias.
    static func uniform(below bound: Int) throws -> Int {
        precondition(bound > 0 && bound <= Int(UInt32.max))
        let upper = UInt32(bound)
        let threshold = (0 &- upper) % upper
        while true {
            var value: UInt32 = 0
            let status = withUnsafeMutableBytes(of: &value) { SecRandomCopyBytes(kSecRandomDefault, 4, $0.baseAddress!) }
            guard status == errSecSuccess else { throw PasswordGeneratorError.randomGenerationFailed }
            if value >= threshold {
                return Int(value % upper)
            }
        }
    }
}
