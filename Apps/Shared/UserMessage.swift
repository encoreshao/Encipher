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
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
