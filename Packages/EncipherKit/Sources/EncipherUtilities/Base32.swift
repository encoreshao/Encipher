import Foundation

/// RFC 4648 Base32, as used by `otpauth://` secrets.
public enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    private static let lookup: [Character: UInt8] = Dictionary(
        uniqueKeysWithValues: alphabet.enumerated().map { ($1, UInt8($0)) }
    )

    public static func encode(_ data: Data) -> String {
        var output = ""
        var buffer = 0
        var bits = 0
        for byte in data {
            buffer = ((buffer << 8) | Int(byte)) & 0xFFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                output.append(alphabet[(buffer >> bits) & 0x1F])
            }
        }
        if bits > 0 {
            output.append(alphabet[(buffer << (5 - bits)) & 0x1F])
        }
        while output.count % 8 != 0 {
            output.append("=")
        }
        return output
    }

    /// Case-insensitive; ignores spaces, hyphens and padding, since users paste
    /// secrets in many shapes. Returns nil for invalid symbols or impossible lengths.
    public static func decode(_ string: String) -> Data? {
        let symbols = string.uppercased().filter { $0 != " " && $0 != "-" && $0 != "=" }
        guard ![1, 3, 6].contains(symbols.count % 8) else { return nil }
        var output = Data()
        var buffer = 0
        var bits = 0
        for char in symbols {
            guard let value = lookup[char] else { return nil }
            buffer = ((buffer << 5) | Int(value)) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> bits) & 0xFF))
            }
        }
        return output
    }
}
