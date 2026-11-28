public enum CryptoError: Error, Equatable, Sendable {
    /// Wrong password / recovery key, or the ciphertext was tampered with. Deliberately indistinguishable.
    case authenticationFailed
    case invalidKDFParams(String)
    case keyDerivationFailed
    case malformedCiphertext
    case invalidRecoveryKey
    case unsupportedFormatVersion(Int)
    case randomGenerationFailed
}
