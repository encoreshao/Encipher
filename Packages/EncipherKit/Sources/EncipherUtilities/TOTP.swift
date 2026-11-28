import CryptoKit
import EncipherModels
import Foundation

public enum TOTPError: Error, Equatable, Sendable {
    case invalidConfig
}

/// RFC 6238 time-based one-time passwords.
public enum TOTP {
    public static let allowedDigits = 6...8
    public static let allowedPeriods = 1...300

    public static func isValid(_ config: TOTPConfig) -> Bool {
        !config.secret.isEmpty && allowedDigits.contains(config.digits) && allowedPeriods.contains(config.period)
    }

    public static func code(for config: TOTPConfig, at date: Date) throws -> String {
        guard isValid(config) else { throw TOTPError.invalidConfig }
        let counter = UInt64(max(0, date.timeIntervalSince1970) / Double(config.period))
        let message = withUnsafeBytes(of: counter.bigEndian) { Data($0) }
        let key = SymmetricKey(data: config.secret)

        let mac: [UInt8] = switch config.algorithm {
        case .sha1: Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }

        let offset = Int(mac[mac.count - 1] & 0x0F)
        let truncated = (UInt32(mac[offset] & 0x7F) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        let modulus = (0..<config.digits).reduce(UInt32(1)) { acc, _ in acc * 10 }
        let value = String(truncated % modulus)
        return String(repeating: "0", count: config.digits - value.count) + value
    }

    /// Seconds until the current code rolls over, for the countdown ring.
    public static func secondsRemaining(for config: TOTPConfig, at date: Date) -> Int {
        let period = max(config.period, 1)
        let elapsed = Int(max(0, date.timeIntervalSince1970)) % period
        return period - elapsed
    }
}
