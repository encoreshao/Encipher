import EncipherAutoFillCore
import EncipherCrypto
import EncipherModels
import EncipherUtilities
import EncipherVault
import Foundation
import Observation

@MainActor
@Observable
final class AutoFillModel {
    struct PasskeyRegistrationRequest {
        let relyingPartyID: String
        let userName: String
        let userHandle: Data
        let clientDataHash: Data
        let supportedAlgorithms: [Int]
    }

    enum Request {
        /// `itemID` is set when the user picked a specific QuickType suggestion.
        case password(serviceIdentifiers: [String], itemID: UUID?)
        /// `allowedCredentialIDs` empty means any passkey for the relying party.
        case passkeyAssertion(relyingPartyID: String, clientDataHash: Data, allowedCredentialIDs: [Data], itemID: UUID?)
        case passkeyRegistration(PasskeyRegistrationRequest)
        /// A site asked for a verification code (iOS 18 / macOS 15).
        case oneTimeCode(serviceIdentifiers: [String], itemID: UUID?)
    }

    enum Phase {
        case loading
        case noVault
        case locked
        case choosingLogin
        case choosingPasskey
        case confirmingPasskey(PasskeyRegistrationRequest)
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var matches: [VaultItem] = []
    private(set) var allLogins: [VaultItem] = []
    private(set) var passkeys: [VaultItem] = []
    private(set) var siteName = ""
    private(set) var biometricStatus: BiometricStatus = .unavailable
    /// The site already has a passkey for this account in the vault; saving replaces it.
    private(set) var registrationReplacesExisting = false
    var searchText = ""

    @ObservationIgnored var onPassword: (_ username: String, _ password: String) -> Void = { _, _ in }
    @ObservationIgnored var onPasskeyAssertion: (PasskeyAuthenticator.Assertion, _ relyingPartyID: String, _ clientDataHash: Data) -> Void = { _, _, _ in }
    @ObservationIgnored var onOneTimeCode: (_ code: String) -> Void = { _ in }
    @ObservationIgnored var onPasskeyRegistration: (PasskeyAuthenticator.Registration, PasskeyRegistrationRequest, _ itemID: UUID) async -> Void = { _, _, _ in }
    @ObservationIgnored var onCancel: () -> Void = {}

    @ObservationIgnored private var session: VaultSession?
    @ObservationIgnored private var request: Request = .password(serviceIdentifiers: [], itemID: nil)
    @ObservationIgnored private let matcher = PublicSuffixList.bundled.map(DomainMatcher.init(suffixList:))

    var otherLogins: [VaultItem] {
        let matchIDs = Set(matches.map(\.id))
        let terms = searchText.split(whereSeparator: \.isWhitespace).map(String.init)
        return allLogins.filter { item in
            guard !matchIDs.contains(item.id) else { return false }
            guard !terms.isEmpty else { return true }
            let fields = [item.title, Self.username(of: item)]
            return terms.allSatisfy { term in
                fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
    }

    var biometricOption: BiometricOption? {
        guard let kind = biometricStatus.availableKind else { return nil }
        return BiometricOption(kind: kind, autoPrompt: true) { [weak self] context in
            await self?.unlockWithBiometrics(context: context)
        }
    }

    func start(_ request: Request) async {
        self.request = request
        switch request {
        case .password(let identifiers, _):
            siteName = identifiers.first.map { matcher?.registrableDomain(of: $0) ?? $0 } ?? ""
        case .passkeyAssertion(let relyingPartyID, _, _, _):
            siteName = relyingPartyID
        case .passkeyRegistration(let registration):
            siteName = registration.relyingPartyID
        case .oneTimeCode(let identifiers, _):
            siteName = identifiers.first.map { matcher?.registrableDomain(of: $0) ?? $0 } ?? ""
        }
        do {
            // The extension process is short-lived, so it doesn't run the idle timer.
            let session = try VaultEnvironment.makeSession(autoLockInterval: nil)
            self.session = session
            biometricStatus = (try? await session.biometricStatus()) ?? .unavailable
            phase = try await session.state() == .noVault ? .noVault : .locked
        } catch {
            phase = .failed(UserMessage.for(error))
        }
    }

    // MARK: Unlock

    func unlock(password: String) async -> String? {
        await unlock { try await $0.unlock(password: password) }
    }

    func unlock(recoveryKey: String) async -> String? {
        await unlock { try await $0.unlock(recoveryKey: RecoveryKey(displayString: recoveryKey)) }
    }

    func unlockWithBiometrics(context: BiometricContext? = nil) async -> String? {
        let message = await unlock { try await $0.unlockWithBiometrics(reason: String(localized: "Unlock Encipher to sign in"), context: context) }
        if message != nil, let session {
            biometricStatus = (try? await session.biometricStatus()) ?? .unavailable
        }
        return message
    }

    private func unlock(_ body: (VaultSession) async throws -> Void) async -> String? {
        guard let session else { return String(localized: "The vault isn't available.") }
        do {
            try await body(session)
        } catch BiometricError.cancelled {
            return nil
        } catch {
            return UserMessage.for(error)
        }
        await didUnlock(items: (try? await session.items()) ?? [])
        return nil
    }

    private func didUnlock(items: [VaultItem]) async {
        switch request {
        case .password(let identifiers, let itemID), .oneTimeCode(let identifiers, let itemID):
            let wantsCode = if case .oneTimeCode = request { true } else { false }
            let logins = items.filter { item in
                guard case .login(let login) = item.content else { return false }
                return !wantsCode || login.totp != nil
            }
            if let itemID, let item = logins.first(where: { $0.id == itemID }) {
                select(item)
                return
            }
            var seen = Set<UUID>()
            matches = identifiers
                .flatMap { matcher?.logins(in: logins, matching: $0) ?? [] }
                .filter { seen.insert($0.id).inserted }
            allLogins = logins
            phase = .choosingLogin

        case .passkeyAssertion(let relyingPartyID, _, let allowed, let itemID):
            // Relying party IDs come from the browser's verified origin, so exact matching is safe.
            passkeys = items.filter { item in
                guard case .passkey(let passkey) = item.content else { return false }
                return passkey.relyingPartyID == relyingPartyID && (allowed.isEmpty || allowed.contains(passkey.credentialID))
            }
            if let itemID, let item = passkeys.first(where: { $0.id == itemID }) {
                select(item)
                return
            }
            phase = .choosingPasskey

        case .passkeyRegistration(let registration):
            registrationReplacesExisting = items.contains { item in
                guard case .passkey(let passkey) = item.content else { return false }
                return passkey.relyingPartyID == registration.relyingPartyID && passkey.userHandle == registration.userHandle
            }
            phase = .confirmingPasskey(registration)
        }
    }

    // MARK: Actions

    func select(_ item: VaultItem) {
        switch (item.content, request) {
        case (.login(let login), .password):
            onPassword(login.username, login.password)
        case (.passkey(let passkey), .passkeyAssertion(_, let clientDataHash, _, _)):
            do {
                let assertion = try PasskeyAuthenticator.assert(passkey, clientDataHash: clientDataHash)
                onPasskeyAssertion(assertion, passkey.relyingPartyID, clientDataHash)
            } catch {
                phase = .failed(String(localized: "This passkey is damaged and can't be used."))
            }
        case (.login(let login), .oneTimeCode):
            guard let totp = login.totp, let code = try? TOTP.code(for: totp, at: .now) else { return }
            onOneTimeCode(code)
        default:
            break
        }
    }

    /// Only password requests for a known site can create a login from here.
    var canCreateLogin: Bool {
        if case .password(let identifiers, _) = request { !identifiers.isEmpty } else { false }
    }

    var newLoginWebsite: String {
        if case .password(let identifiers, _) = request { identifiers.first ?? "" } else { "" }
    }

    /// Saves a new login for the requesting site and fills it straight away.
    func createLogin(username: String, password: String) async -> String? {
        guard let session else { return String(localized: "The vault isn't available.") }
        let item = VaultItem(
            title: siteName.isEmpty ? newLoginWebsite : siteName,
            content: .login(Login(username: username, password: password, urls: [LoginURL(newLoginWebsite)]))
        )
        do {
            try await session.save(item)
        } catch {
            return UserMessage.for(error)
        }
        onPassword(username, password)
        return nil
    }

    /// Creates the passkey and stores it as a vault item. A passkey for the same account on
    /// the same site is replaced, as WebAuthn expects.
    func savePasskey(_ registration: PasskeyRegistrationRequest) async -> String? {
        guard let session else { return String(localized: "The vault isn't available.") }
        do {
            let created = try PasskeyAuthenticator.register(
                relyingPartyID: registration.relyingPartyID,
                userName: registration.userName,
                userHandle: registration.userHandle,
                supportedAlgorithms: registration.supportedAlgorithms
            )
            let existing = try await session.items().first { item in
                guard case .passkey(let passkey) = item.content else { return false }
                return passkey.relyingPartyID == registration.relyingPartyID && passkey.userHandle == registration.userHandle
            }
            var item = existing ?? VaultItem(title: registration.relyingPartyID, content: .passkey(created.passkey))
            item.content = .passkey(created.passkey)
            let saved = try await session.save(item)
            await onPasskeyRegistration(created, registration, saved.id)
            return nil
        } catch PasskeyError.unsupportedAlgorithm {
            return String(localized: "This website asked for a passkey type Encipher doesn't support.")
        } catch {
            return UserMessage.for(error)
        }
    }

    private static func username(of item: VaultItem) -> String {
        if case .login(let login) = item.content { return login.username }
        return ""
    }
}
