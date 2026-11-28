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
        // A login saved for an https site is never offered on plain http, where a network
        // attacker could be serving the page.
        if stored.lowercased().hasPrefix("https://"), candidateURL.scheme?.lowercased() == "http" {
            return false
        }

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
            return Self.isSameOrigin(storedURL, candidateURL) && Self.pathContinues(storedURL, into: candidateURL)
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

    private static func isSameOrigin(_ a: URL, _ b: URL) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host().map(PublicSuffixList.normalize) == b.host().map(PublicSuffixList.normalize)
            && effectivePort(a) == effectivePort(b)
    }

    /// "/admin" covers "/admin" and "/admin/…", not "/administrator".
    private static func pathContinues(_ base: URL, into candidate: URL) -> Bool {
        let basePath = base.path(percentEncoded: true)
        guard !basePath.isEmpty, basePath != "/" else { return true }
        let candidatePath = candidate.path(percentEncoded: true)
        guard candidatePath.hasPrefix(basePath) else { return false }
        let rest = candidatePath.dropFirst(basePath.count)
        return basePath.hasSuffix("/") || rest.isEmpty || rest.hasPrefix("/")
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
