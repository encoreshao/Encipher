import CryptoKit
import Foundation

/// AES-256-GCM with a random 96-bit nonce. Output layout: nonce(12) | ciphertext | tag(16).
public enum AEAD {
    static let overhead = 12 + 16

    public static func seal(_ plaintext: Data, key: SymmetricKey, aad: AssociatedData) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(), authenticating: aad.bytes)
        guard let combined = box.combined else { throw CryptoError.malformedCiphertext }
        return combined
    }

    public static func open(_ combined: Data, key: SymmetricKey, aad: AssociatedData) throws -> Data {
        guard combined.count >= overhead else { throw CryptoError.malformedCiphertext }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: aad.bytes)
        } catch {
            throw CryptoError.authenticationFailed
        }
    }
}
