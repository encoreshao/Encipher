import EncipherCrypto
import EncipherVault

extension BiometryKind {
    var displayName: String {
        switch self {
        case .faceID: String(localized: "Face ID")
        case .touchID: String(localized: "Touch ID")
        case .opticID: String(localized: "Optic ID")
        case .none: String(localized: "Biometrics")
        }
    }

    var systemImage: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .none: "lock"
        }
    }
}

extension PasswordRequiredReason {
    var message: String {
        switch self {
        case .restarted:
            String(localized: "Enter your master password after restarting your device.")
        case .expired:
            String(localized: "For your security, enter your master password at least every 14 days.")
        case .vaultKeyChanged:
            String(localized: "Your vault key was changed on another device. Enter your master password.")
        }
    }
}

extension BiometricStatus {
    var passwordNotice: String? {
        if case .passwordRequired(let reason) = self { reason.message } else { nil }
    }

    var availableKind: BiometryKind? {
        if case .available(let kind) = self { kind } else { nil }
    }
}
