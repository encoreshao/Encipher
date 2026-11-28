import Foundation

/// Mozilla Public Suffix List, including the private section (github.io, blogspot.com, …),
/// so tenants of shared hosting are treated as separate sites.
public final class PublicSuffixList: Sendable {
    private let rules: Set<String>
    private let wildcards: Set<String>
    private let exceptions: Set<String>

    public static let bundled: PublicSuffixList? = {
        guard let url = Bundle.module.url(forResource: "public_suffix_list", withExtension: "dat"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        return PublicSuffixList(contents: text)
    }()

    public init(contents: String) {
        var rules = Set<String>()
        var wildcards = Set<String>()
        var exceptions = Set<String>()
        for line in contents.split(whereSeparator: \.isNewline) {
            guard let token = line.split(whereSeparator: \.isWhitespace).first, !token.hasPrefix("//") else { continue }
            let rule = token.lowercased()
            if rule.hasPrefix("!") {
                exceptions.insert(String(rule.dropFirst()))
            } else if rule.hasPrefix("*.") {
                wildcards.insert(String(rule.dropFirst(2)))
            } else {
                rules.insert(rule)
            }
        }
        self.rules = rules
        self.wildcards = wildcards
        self.exceptions = exceptions
    }

    /// The public suffix plus one label (eTLD+1), or nil if the host is itself a public suffix.
    /// IP addresses are returned unchanged.
    public func registrableDomain(for host: String) -> String? {
        let host = Self.normalize(host)
        guard !host.isEmpty else { return nil }
        if Self.isIPAddress(host) { return host }

        let labels = host.split(separator: ".").map(String.init)
        let suffixLength = publicSuffixLength(labels)
        guard labels.count > suffixLength else { return nil }
        return labels.suffix(suffixLength + 1).joined(separator: ".")
    }

    private func publicSuffixLength(_ labels: [String]) -> Int {
        for i in labels.indices {
            let candidate = labels[i...].joined(separator: ".")
            if exceptions.contains(candidate) {
                return labels.count - i - 1
            }
        }
        for i in labels.indices {
            let candidate = labels[i...].joined(separator: ".")
            let parent = labels[(i + 1)...].joined(separator: ".")
            if rules.contains(candidate) || (!parent.isEmpty && wildcards.contains(parent)) {
                return labels.count - i
            }
        }
        return 1
    }

    static func normalize(_ host: String) -> String {
        var host = host.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    static func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}
