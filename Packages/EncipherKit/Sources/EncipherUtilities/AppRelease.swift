import Foundation

public enum UpdateCheckError: Error, Equatable, Sendable {
    case unexpectedResponse
}

/// The version of Encipher on the App Store.
public struct AppRelease: Codable, Equatable, Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public let version: String
    let appID: Int

    public var page: URL { URL(string: "https://apps.apple.com/app/id\(appID)")! }

    public func isNewer(than current: String) -> Bool {
        let new = Self.numbers(version), old = Self.numbers(current)
        let count = max(new.count, old.count)
        func padded(_ numbers: [Int]) -> [Int] { numbers + Array(repeating: 0, count: count - numbers.count) }
        return padded(old).lexicographicallyPrecedes(padded(new))
    }

    private static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// nil when the App Store doesn't list the app.
    public static func latest(bundleID: String, isMac: Bool, fetch: Fetch) async throws -> AppRelease? {
        struct Response: Decodable {
            struct App: Decodable {
                let version: String
                let trackId: Int
            }
            let results: [App]
        }
        var url = URLComponents(string: "https://itunes.apple.com/lookup")!
        url.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "entity", value: isMac ? "macSoftware" : "software"),
        ]
        var request = URLRequest(url: url.url!)
        request.setValue("Encipher", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetch(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let results = try? JSONDecoder().decode(Response.self, from: data).results
        else { throw UpdateCheckError.unexpectedResponse }
        return results.first.map { AppRelease(version: $0.version, appID: $0.trackId) }
    }
}
