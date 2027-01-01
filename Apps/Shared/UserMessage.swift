import EncipherCrypto
import EncipherVault
import Foundation

enum UserMessage {
    static func `for`(_ error: any Error) -> String {
        if let error = error as? CryptoError {
            switch error {
            case .authenticationFailed:
                return String(localized: "That password or recovery key is incorrect.")
            case .invalidRecoveryKey:
                return String(localized: "That recovery key isn't valid. Check it for typos.")
            default:
                break
            }
        }
        if let error = error as? VaultSessionError {
            switch error {
            case .passwordTooShort(let minimum):
                return String(localized: "Use at least \(minimum) characters.")
            case .passwordTooWeak:
                return String(localized: "That password is too easy to guess. Try three or more unrelated words.")
            case .locked:
                return String(localized: "The vault is locked.")
            case .noVault:
                return String(localized: "No vault has been created yet.")
            case .undecryptableItemsPresent:
                return String(localized: "Some items can't be decrypted on this device, so the key can't be rotated yet.")
            case .biometricsUnavailable:
                return String(localized: "Face ID or Touch ID isn't available.")
            case .passwordRequired(let reason):
                return reason.message
            case .passwordChangedOnAnotherDevice:
                return String(localized: "Your master password was changed on another device. Use the new password.")
            case .vaultKeyReplaced:
                return String(localized: "Your vault key was replaced on another device. Use your current master password or the newest recovery key.")
            default:
                break
            }
        }
        if let error = error as? VaultBackupError {
            switch error {
            case .tooLarge:
                return String(localized: "That file is too large to be an Encipher backup.")
            case .notABackup:
                return String(localized: "That file isn't an Encipher backup.")
            case .unsupportedVersion:
                return String(localized: "That backup was made by a newer version of Encipher. Update the app and try again.")
            }
        }
        if let error = error as? BiometricError {
            switch error {
            case .keyInvalidated:
                return String(localized: "Your Face ID or Touch ID settings changed. Enter your master password, then turn biometric unlock back on in Settings.")
            case .unavailable:
                return String(localized: "Face ID or Touch ID isn't available right now.")
            case .cancelled:
                return String(localized: "Cancelled.")
            case .failed(let code):
                return String(localized: "Biometric unlock failed (\(String(code))).")
            }
        }
        return error.localizedDescription
    }
}
