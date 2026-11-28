import EncipherModels
import Foundation

public enum OTPAuthError: Error, Equatable, Sendable {
    case notOTPAuth
    case unsupportedType(String)
    case missingSecret
    case invalidSecret
    case invalidParameter(String)
}

/// Parses the `otpauth://totp/...` URIs found in 2FA setup QR codes.
public struct OTPAuthURI: Equatable, Sendable {
    public let config: TOTPConfig
    public let issuer: String?
    public let account: String

    public init(_ string: String) throws {
        guard let components = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "otpauth"
        else { throw OTPAuthError.notOTPAuth }

        let type = components.host?.lowercased() ?? ""
        guard type == "totp" else { throw OTPAuthError.unsupportedType(type) }

        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            params[item.name.lowercased()] = item.value
        }

        guard let secretString = params["secret"], !secretString.isEmpty else { throw OTPAuthError.missingSecret }
        guard let secret = Base32.decode(secretString), !secret.isEmpty else { throw OTPAuthError.invalidSecret }

        let algorithm: TOTPConfig.Algorithm
        switch params["algorithm"]?.uppercased() {
        case nil, "SHA1": algorithm = .sha1
        case "SHA256": algorithm = .sha256
        case "SHA512": algorithm = .sha512
        case let other?: throw OTPAuthError.invalidParameter("algorithm=\(other)")
        }

        let digits = try Self.integer(params["digits"], default: 6, name: "digits", allowed: TOTP.allowedDigits)
        let period = try Self.integer(params["period"], default: 30, name: "period", allowed: TOTP.allowedPeriods)

        let label = String(components.path.drop(while: { $0 == "/" }))
        let labelParts = label.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let labelIssuer = labelParts.count == 2 ? labelParts[0] : nil

        config = TOTPConfig(secret: secret, algorithm: algorithm, digits: digits, period: period)
        issuer = params["issuer"].flatMap { $0.isEmpty ? nil : $0 } ?? labelIssuer
        account = labelParts.last ?? ""
    }

    private static func integer(_ value: String?, default defaultValue: Int, name: String, allowed: ClosedRange<Int>) throws -> Int {
        guard let value else { return defaultValue }
        guard let number = Int(value), allowed.contains(number) else {
            throw OTPAuthError.invalidParameter("\(name)=\(value)")
        }
        return number
    }
}
