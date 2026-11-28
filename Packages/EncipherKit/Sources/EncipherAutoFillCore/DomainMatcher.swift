import EncipherModels
import Foundation

public struct DomainMatcher: Sendable {
    private let suffixList: PublicSuffixList

    public init(suffixList: PublicSuffixList) {
        self.suffixList = suffixList
    }

    /// Whether a login saved for `stored` may be offered on `candidate` (a URL or bare domain
    /// from the AutoFill request).
    public func matches(stored: String, candidate: String, mode: URLMatchMode = .domain) -> Bool {
        guard let storedURL = Self.parse(stored), let candidateURL = Self.parse(candidate),
              let storedHost = storedURL.host(), let candidateHost = candidateURL.host()
        else { return false }

        switch mode {
        case .never:
            return false
        case .domain:
            guard let a = suffixList.registrableDomain(for: storedHost),
                  let b = suffixList.registrableDomain(for: candidateHost)
            else { return false }
            return a == b
        case .host:
            return PublicSuffixList.normalize(storedHost) == PublicSuffixList.normalize(candidateHost)
                && Self.effectivePort(storedURL) == Self.effectivePort(candidateURL)
        case .startsWith:
            return candidateURL.absoluteString.lowercased().hasPrefix(storedURL.absoluteString.lowercased())
        }
    }

    public func logins(in items: [VaultItem], matching candidate: String) -> [VaultItem] {
        items.filter { item in
            guard case .login(let login) = item.content else { return false }
            return login.urls.contains { matches(stored: $0.value, candidate: candidate, mode: $0.matchMode ?? .domain) }
        }
    }

    public func registrableDomain(of urlOrHost: String) -> String? {
        Self.parse(urlOrHost)?.host().flatMap(suffixList.registrableDomain(for:))
    }

    static func parse(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        return URL(string: withScheme)
    }

    private static func effectivePort(_ url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }
}
