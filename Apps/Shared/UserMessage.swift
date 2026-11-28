import EncipherCrypto
import EncipherVault
import Foundation

enum UserMessage {
    static func `for`(_ error: any Error) -> String {
        if let error = error as? CryptoError {
            switch error {
            case .authenticationFailed:
                return "That password or recovery key is incorrect."
            case .invalidRecoveryKey:
                return "That recovery key isn't valid. Check it for typos."
            default:
                break
            }
        }
        if let error = error as? VaultSessionError {
            switch error {
            case .passwordTooShort(let minimum):
                return "Use at least \(minimum) characters."
            case .locked:
                return "The vault is locked."
            case .noVault:
                return "No vault has been created yet."
            case .undecryptableItemsPresent:
                return "Some items can't be decrypted on this device, so the key can't be rotated yet."
            case .biometricsUnavailable:
                return "Face ID or Touch ID isn't available."
            case .passwordRequired(let reason):
                return reason.message
            case .passwordChangedOnAnotherDevice:
                return "Your master password was changed on another device. Use the new password."
            default:
                break
            }
        }
        if let error = error as? VaultBackupError {
            switch error {
            case .tooLarge:
                return "That file is too large to be an Encipher backup."
            case .notABackup:
                return "That file isn't an Encipher backup."
            case .unsupportedVersion:
                return "That backup was made by a newer version of Encipher. Update the app and try again."
            }
        }
        if let error = error as? BiometricError {
            switch error {
            case .keyInvalidated:
                return "Your Face ID or Touch ID settings changed. Enter your master password, then turn biometric unlock back on in Settings."
            case .unavailable:
                return "Face ID or Touch ID isn't available right now."
            case .cancelled:
                return "Cancelled."
            case .failed(let code):
                return "Biometric unlock failed (\(code))."
            }
        }
        return error.localizedDescription
    }
}
