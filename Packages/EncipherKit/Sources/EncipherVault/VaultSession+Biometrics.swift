import CryptoKit
import EncipherCrypto
import Foundation
import OSLog

private let logger = Logger(subsystem: "com.ekohe.encipher", category: "biometrics")

extension VaultSession {
    public nonisolated func availableBiometry() -> BiometryKind {
        biometrics?.wrapper.biometryKind() ?? .none
    }

    public func biometricStatus(now: Date = Date()) throws -> BiometricStatus {
        guard let biometrics else { return .unavailable }
        let kind = biometrics.wrapper.biometryKind()
        guard kind != .none else { return .unavailable }
        guard let enrollment = try biometrics.store.load(),
              let header = try? currentHeader(),
              enrollment.vaultID == header.vaultID
        else { return .disabled }

        if enrollment.keyVersion != header.keyVersion {
            return .passwordRequired(.vaultKeyChanged)
        }
        if let current = biometrics.bootTime(), let enrolled = enrollment.bootTime,
           abs(current.timeIntervalSince(enrolled)) > 1 {
            return .passwordRequired(.restarted)
        }
        if now.timeIntervalSince(enrollment.lastPasswordUnlockAt) > biometrics.passwordReentryInterval {
            return .passwordRequired(.expired)
        }
        return .available(kind)
    }

    /// Requires an unlocked vault. Keeps the time of the last real password entry, so turning
    /// biometrics off and on again can't extend the re-entry deadline.
    public func enableBiometrics() throws {
        guard let biometrics, biometrics.wrapper.biometryKind() != .none else {
            throw VaultSessionError.biometricsUnavailable
        }
        let session = try requireUnlocked()
        try biometrics.wrapper.createKey()
        try biometrics.store.save(BiometricEnrollment(
            vaultID: session.header.vaultID,
            keyVersion: session.header.keyVersion,
            wrappedVaultKey: biometrics.wrapper.wrap(session.vaultKey),
            lastPasswordUnlockAt: session.lastPasswordUnlockAt,
            bootTime: biometrics.bootTime()
        ))
    }

    public func disableBiometrics() throws {
        guard let biometrics else { return }
        try biometrics.store.delete()
        try biometrics.wrapper.deleteKey()
    }

    /// Pass a `context` to authenticate it here (the caller shows it) instead of via the system prompt.
    public func unlockWithBiometrics(reason: String, context: BiometricContext? = nil, now: Date = Date()) async throws {
        guard let biometrics else { throw VaultSessionError.biometricsUnavailable }
        switch try biometricStatus(now: now) {
        case .available:
            break
        case .passwordRequired(let reason):
            throw VaultSessionError.passwordRequired(reason)
        case .disabled, .unavailable:
            throw VaultSessionError.biometricsUnavailable
        }
        guard let enrollment = try biometrics.store.load() else { throw VaultSessionError.biometricsUnavailable }
        try await context?.authenticate(reason: reason)
        var header = try currentHeader()

        let key: SymmetricKey
        do {
            key = try biometrics.wrapper.unwrap(enrollment.wrappedVaultKey, reason: reason, context: context)
        } catch BiometricError.keyInvalidated {
            logger.error("Turning off biometric unlock: the Secure Enclave key is gone or no longer matches")
            try? disableBiometrics()
            throw BiometricError.keyInvalidated
        }
        if (try? VaultKeyring.verifyVaultKey(key, against: header)) == nil {
            // Same key version (checked by the status above), so a header that doesn't verify
            // with this key is forged: fall back to the last trusted one if it does.
            if let previous = try database.previousHeader(vaultID: header.vaultID),
               (try? VaultKeyring.verifyVaultKey(key, against: previous)) != nil {
                try database.restorePreviousHeader(vaultID: header.vaultID)
                header = previous
            } else {
                logger.error("Turning off biometric unlock: the stored key doesn't open this vault")
                try? disableBiometrics()
                throw VaultSessionError.passwordRequired(.vaultKeyChanged)
            }
        } else {
            try database.confirmHeader(vaultID: header.vaultID)
        }
        try open(header: header, key: key, now: now, lastPasswordUnlockAt: enrollment.lastPasswordUnlockAt)
    }

    /// After the master password or recovery key was entered: restart the re-entry clock and
    /// re-wrap the vault key if it was rotated since enrollment.
    func refreshBiometricEnrollment(now: Date) {
        guard let biometrics, let session = unlocked,
              var enrollment = try? biometrics.store.load(),
              enrollment.vaultID == session.header.vaultID
        else { return }

        if enrollment.keyVersion != session.header.keyVersion {
            guard let wrapped = try? biometrics.wrapper.wrap(session.vaultKey) else {
                logger.error("Turning off biometric unlock: re-wrapping the rotated vault key failed")
                try? disableBiometrics()
                return
            }
            enrollment.wrappedVaultKey = wrapped
            enrollment.keyVersion = session.header.keyVersion
        }
        enrollment.lastPasswordUnlockAt = now
        enrollment.bootTime = biometrics.bootTime()
        try? biometrics.store.save(enrollment)
    }
}
