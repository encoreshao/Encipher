import Foundation

/// Owned byte buffer that is zeroed when released. Best effort only: copies made
/// before construction (e.g. the source `String`) are outside its control.
public final class SecretBytes: @unchecked Sendable {
    private var storage: [UInt8]

    public init(_ bytes: [UInt8]) {
        storage = bytes
    }

    /// Passwords are NFC-normalised so the same password typed on macOS and iOS
    /// (which may produce different Unicode compositions) derives the same key.
    public convenience init(password: String) {
        self.init(Array(password.precomposedStringWithCanonicalMapping.utf8))
    }

    public var count: Int { storage.count }

    public func withBytes<R>(_ body: ([UInt8]) throws -> R) rethrows -> R {
        try body(storage)
    }

    public func wipe() {
        storage.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = memset_s(base, raw.count, 0, raw.count)
        }
        storage.removeAll()
    }

    deinit { wipe() }
}
