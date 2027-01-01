import AuthenticationServices
import EncipherAutoFillCore
import EncipherModels

/// Publishes (domain, username) pairs and passkey identities to the system so QuickType can
/// suggest them while the vault is locked. Secrets are never included; filling and signing
/// still go through the extension.
struct CredentialIdentityIndexer {
    func update(with items: [VaultItem]) async {
        let store = ASCredentialIdentityStore.shared
        guard await store.state().isEnabled, let suffixList = PublicSuffixList.bundled else { return }
        let matcher = DomainMatcher(suffixList: suffixList)

        var identities: [any ASCredentialIdentity] = []
        for item in items {
            if case .passkey(let passkey) = item.content {
                identities.append(ASPasskeyCredentialIdentity(
                    relyingPartyIdentifier: passkey.relyingPartyID,
                    userName: passkey.username,
                    credentialID: passkey.credentialID,
                    userHandle: passkey.userHandle,
                    recordIdentifier: item.id.uuidString
                ))
                continue
            }
            guard case .login(let login) = item.content else { continue }
            var domains = Set<String>()
            for url in login.urls where url.matchMode != .never {
                guard let domain = matcher.registrableDomain(of: url.value), domains.insert(domain).inserted else { continue }
                let service = ASCredentialServiceIdentifier(identifier: domain, type: .domain)
                if !login.password.isEmpty {
                    identities.append(ASPasswordCredentialIdentity(
                        serviceIdentifier: service, user: login.username, recordIdentifier: item.id.uuidString
                    ))
                }
                if login.totp != nil, #available(iOS 18.0, macOS 15.0, *) {
                    identities.append(ASOneTimeCodeCredentialIdentity(
                        serviceIdentifier: service,
                        label: login.username.isEmpty ? item.title : login.username,
                        recordIdentifier: item.id.uuidString
                    ))
                }
            }
        }
        // A newer update has already started.
        guard !Task.isCancelled else { return }
        try? await store.replaceCredentialIdentities(identities)
    }
}
