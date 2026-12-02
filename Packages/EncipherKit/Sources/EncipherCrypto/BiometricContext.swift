import Foundation
import LocalAuthentication

/// An authentication context the app can show and evaluate itself, so the Secure Enclave key
/// opens with it instead of raising the system prompt (e.g. Touch ID drawn inside the lock screen).
public final class BiometricContext: @unchecked Sendable {
    public let laContext = LAContext()

    public init() {}

    public func authenticate(reason: String) async throws {
        do {
            try await laContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        } catch {
            throw SecureEnclaveKeyWrapper.map(error as NSError)
        }
    }

    public func cancel() {
        laContext.invalidate()
    }
}
