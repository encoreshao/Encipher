import AuthenticationServices
import EncipherAutoFillCore
import EncipherModels

/// Publishes (domain, username) pairs to the system so QuickType can suggest logins while
/// the vault is locked. Passwords are never included; filling still goes through the extension.
struct CredentialIdentityIndexer {
    func update(with items: [VaultItem]) async {
        let store = ASCredentialIdentityStore.shared
        guard await store.state().isEnabled, let suffixList = PublicSuffixList.bundled else { return }
        let matcher = DomainMatcher(suffixList: suffixList)

        var identities: [any ASCredentialIdentity] = []
        for item in items {
            guard case .login(let login) = item.content, !login.password.isEmpty else { continue }
            var domains = Set<String>()
            for url in login.urls where url.matchMode != .never {
                guard let domain = matcher.registrableDomain(of: url.value), domains.insert(domain).inserted else { continue }
                identities.append(ASPasswordCredentialIdentity(
                    serviceIdentifier: ASCredentialServiceIdentifier(identifier: domain, type: .domain),
                    user: login.username,
                    recordIdentifier: item.id.uuidString
                ))
            }
        }
        try? await store.replaceCredentialIdentities(identities)
    }
}
