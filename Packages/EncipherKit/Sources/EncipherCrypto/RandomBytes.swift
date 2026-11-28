import Foundation
import Security

enum RandomBytes {
    static func generate(count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw CryptoError.randomGenerationFailed }
        return bytes
    }
}
