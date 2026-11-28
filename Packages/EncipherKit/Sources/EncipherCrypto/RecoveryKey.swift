import CryptoKit
import Foundation

/// 128-bit random secret shown once at onboarding. Rendered as 32 Crockford Base32
/// characters (secret + 32-bit checksum) in groups of four, so typos are caught
/// before any decryption is attempted.
public struct RecoveryKey: Sendable {
    static let entropyLength = 16
    static let checksumLength = 4
    private static let symbolCount = 32
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    let entropy: SecretBytes

    init(entropy: [UInt8]) {
        self.entropy = SecretBytes(entropy)
    }

    public static func generate() throws -> RecoveryKey {
        RecoveryKey(entropy: try RandomBytes.generate(count: entropyLength))
    }

    public init(displayString: String) throws {
        var symbols: [UInt8] = []
        for char in displayString.uppercased() where char != "-" && char != " " {
            guard let value = Self.symbolValue(char) else { throw CryptoError.invalidRecoveryKey }
            symbols.append(value)
        }
        guard symbols.count == Self.symbolCount else { throw CryptoError.invalidRecoveryKey }
        let raw = Self.decode(symbols)
        let entropy = Array(raw.prefix(Self.entropyLength))
        guard Array(raw.suffix(Self.checksumLength)) == Self.checksum(entropy) else {
            throw CryptoError.invalidRecoveryKey
        }
        self.init(entropy: entropy)
    }

    public var displayString: String {
        let chars = Self.encode(entropy.withBytes { $0 + Self.checksum($0) })
        return stride(from: 0, to: chars.count, by: 4)
            .map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: "-")
    }

    /// High-entropy input, so HKDF is enough; no slow KDF needed.
    func wrappingKey(vaultID: UUID) -> SymmetricKey {
        entropy.withBytes { bytes in
            HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: bytes),
                salt: Data(vaultID.bytes),
                info: Data("encipher.recovery.v1".utf8),
                outputByteCount: 32
            )
        }
    }

    private static func symbolValue(_ char: Character) -> UInt8? {
        switch char {
        case "O": return 0
        case "I", "L": return 1
        default: return alphabet.firstIndex(of: char).map(UInt8.init)
        }
    }

    private static func checksum(_ entropy: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: entropy).prefix(checksumLength))
    }

    // 20 bytes = 160 bits = exactly 32 symbols, so no padding is needed either way.
    private static func encode(_ bytes: [UInt8]) -> [Character] {
        var output: [Character] = []
        var buffer = 0
        var bits = 0
        for byte in bytes {
            buffer = ((buffer << 8) | Int(byte)) & 0xFFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                output.append(alphabet[(buffer >> bits) & 0x1F])
            }
        }
        return output
    }

    private static func decode(_ symbols: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        var buffer = 0
        var bits = 0
        for symbol in symbols {
            buffer = ((buffer << 5) | Int(symbol)) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> bits) & 0xFF))
            }
        }
        return output
    }
}
