import EncipherModels
import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct Base32Tests {
    static let rfc4648: [(String, String)] = [
        ("", ""), ("f", "MY======"), ("fo", "MZXQ===="), ("foo", "MZXW6==="),
        ("foob", "MZXW6YQ="), ("fooba", "MZXW6YTB"), ("foobar", "MZXW6YTBOI======"),
    ]

    @Test func matchesRFC4648Vectors() {
        for (plain, encoded) in Self.rfc4648 {
            #expect(Base32.encode(Data(plain.utf8)) == encoded)
            #expect(Base32.decode(encoded) == Data(plain.utf8))
        }
    }

    @Test func toleratesLowercaseSpacesAndMissingPadding() {
        #expect(Base32.decode("mzxw 6ytb oi") == Data("foobar".utf8))
    }

    @Test func rejectsInvalidSymbolsAndLengths() {
        #expect(Base32.decode("MZXW1===") == nil)
        #expect(Base32.decode("M") == nil)
        #expect(Base32.decode("MZX") == nil)
    }
}

@Suite struct TOTPTests {
    static let sha1 = TOTPConfig(secret: Data("12345678901234567890".utf8), algorithm: .sha1, digits: 8)
    static let sha256 = TOTPConfig(secret: Data("12345678901234567890123456789012".utf8), algorithm: .sha256, digits: 8)
    static let sha512 = TOTPConfig(
        secret: Data("1234567890123456789012345678901234567890123456789012345678901234".utf8),
        algorithm: .sha512, digits: 8
    )

    // RFC 6238 Appendix B.
    static let vectors: [(TimeInterval, String, String, String)] = [
        (59, "94287082", "46119246", "90693936"),
        (1_111_111_109, "07081804", "68084774", "25091201"),
        (1_111_111_111, "14050471", "67062674", "99943326"),
        (1_234_567_890, "89005924", "91819424", "93441116"),
        (2_000_000_000, "69279037", "90698825", "38618901"),
        (20_000_000_000, "65353130", "77737706", "47863826"),
    ]

    @Test func matchesRFC6238Vectors() throws {
        for (time, expected1, expected256, expected512) in Self.vectors {
            let date = Date(timeIntervalSince1970: time)
            #expect(try TOTP.code(for: Self.sha1, at: date) == expected1)
            #expect(try TOTP.code(for: Self.sha256, at: date) == expected256)
            #expect(try TOTP.code(for: Self.sha512, at: date) == expected512)
        }
    }

    @Test func sixDigitCodeIsLastSixOfEightAndZeroPadded() throws {
        var config = Self.sha1
        config.digits = 6
        #expect(try TOTP.code(for: config, at: Date(timeIntervalSince1970: 1_111_111_109)) == "081804")
    }

    @Test func secondsRemainingCountsDownWithinPeriod() {
        let config = TOTPConfig(secret: Data([1]))
        #expect(TOTP.secondsRemaining(for: config, at: Date(timeIntervalSince1970: 60)) == 30)
        #expect(TOTP.secondsRemaining(for: config, at: Date(timeIntervalSince1970: 89)) == 1)
    }

    @Test func rejectsInvalidConfig() {
        #expect(throws: TOTPError.invalidConfig) { try TOTP.code(for: TOTPConfig(secret: Data()), at: Date()) }
        #expect(throws: TOTPError.invalidConfig) { try TOTP.code(for: TOTPConfig(secret: Data([1]), digits: 4), at: Date()) }
        #expect(throws: TOTPError.invalidConfig) { try TOTP.code(for: TOTPConfig(secret: Data([1]), period: 0), at: Date()) }
    }
}

@Suite struct OTPAuthURITests {
    @Test func parsesTypicalURI() throws {
        let uri = try OTPAuthURI("otpauth://totp/Example:alice@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example")
        #expect(uri.issuer == "Example")
        #expect(uri.account == "alice@example.com")
        #expect(uri.config == TOTPConfig(secret: Base32.decode("JBSWY3DPEHPK3PXP")!))
    }

    @Test func parsesAllParametersAndEncodedLabel() throws {
        let uri = try OTPAuthURI("otpauth://totp/ACME%20Co:john%20doe?secret=GEZDGNBVGY3TQOJQ&algorithm=SHA256&digits=8&period=60")
        #expect(uri.issuer == "ACME Co")
        #expect(uri.account == "john doe")
        #expect(uri.config.algorithm == .sha256)
        #expect(uri.config.digits == 8)
        #expect(uri.config.period == 60)
    }

    @Test func issuerParameterWinsAndLabelWithoutIssuerWorks() throws {
        let uri = try OTPAuthURI("otpauth://totp/bob?secret=GEZDGNBVGY3TQOJQ&issuer=Real")
        #expect(uri.issuer == "Real")
        #expect(uri.account == "bob")
    }

    @Test func rejectsBadInput() {
        #expect(throws: OTPAuthError.notOTPAuth) { try OTPAuthURI("https://example.com") }
        #expect(throws: OTPAuthError.unsupportedType("hotp")) { try OTPAuthURI("otpauth://hotp/x?secret=GEZDGNBV&counter=1") }
        #expect(throws: OTPAuthError.missingSecret) { try OTPAuthURI("otpauth://totp/x") }
        #expect(throws: OTPAuthError.invalidSecret) { try OTPAuthURI("otpauth://totp/x?secret=1111") }
        #expect(throws: OTPAuthError.invalidParameter("digits=4")) { try OTPAuthURI("otpauth://totp/x?secret=GEZDGNBV&digits=4") }
        #expect(throws: OTPAuthError.invalidParameter("algorithm=MD5")) { try OTPAuthURI("otpauth://totp/x?secret=GEZDGNBV&algorithm=MD5") }
    }
}
