import CryptoKit
import Foundation

public enum BreachCheckError: Error, Equatable, Sendable {
    case unexpectedResponse
}

/// Looks passwords up in Have I Been Pwned's public list. Only the first five characters of a
/// password's SHA-1 are sent, which hundreds of other passwords share; the match is made here.
public enum BreachedPasswords {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static func isBreached(_ password: String, fetch: Fetch) async throws -> Bool {
        let hash = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
        var request = URLRequest(url: URL(string: "https://api.pwnedpasswords.com/range/\(hash.prefix(5))")!)
        // Padding hides how many matches there were from anyone watching the response size.
        request.setValue("true", forHTTPHeaderField: "Add-Padding")
        request.setValue("Encipher", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await fetch(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw BreachCheckError.unexpectedResponse }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard !lines.isEmpty else { throw BreachCheckError.unexpectedResponse }
        var isBreached = false
        for line in lines {
            let parts = line.split(separator: ":")
            guard parts.count == 2, parts[0].count == 35, let count = Int(parts[1].trimmingCharacters(in: .whitespaces)) else {
                throw BreachCheckError.unexpectedResponse
            }
            // Padding entries have a count of zero.
            if count > 0, parts[0].uppercased() == hash.dropFirst(5) { isBreached = true }
        }
        return isBreached
    }
}

/// Earlier answers, keyed by the password's SHA-256. Kept on this device only, encrypted.
public struct BreachResults: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let isBreached: Bool
        let checkedAt: Date
    }

    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    private var entries: [String: Entry] = [:]

    public init() {}

    public func isBreached(_ password: String) -> Bool {
        entries[Self.key(password)]?.isBreached == true
    }

    public func needsCheck(_ password: String, now: Date) -> Bool {
        guard let entry = entries[Self.key(password)] else { return true }
        return now.timeIntervalSince(entry.checkedAt) >= Self.maxAge
    }

    public mutating func record(_ password: String, isBreached: Bool, at date: Date) {
        entries[Self.key(password)] = Entry(isBreached: isBreached, checkedAt: date)
    }

    /// Forgets passwords that are no longer in the vault.
    public mutating func keepOnly(_ passwords: Set<String>) {
        let keys = Set(passwords.map(Self.key))
        entries = entries.filter { keys.contains($0.key) }
    }

    private static func key(_ password: String) -> String {
        Data(SHA256.hash(data: Data(password.utf8))).base64EncodedString()
    }
}
