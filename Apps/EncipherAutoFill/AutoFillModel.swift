import EncipherAutoFillCore
import EncipherCrypto
import EncipherModels
import EncipherVault
import Foundation
import Observation

@MainActor
@Observable
final class AutoFillModel {
    enum Phase {
        case loading
        case noVault
        case locked
        case unlocked
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var matches: [VaultItem] = []
    private(set) var allLogins: [VaultItem] = []
    private(set) var siteName = ""
    private(set) var biometricStatus: BiometricStatus = .unavailable
    var searchText = ""

    @ObservationIgnored var onSelect: (_ username: String, _ password: String) -> Void = { _, _ in }
    @ObservationIgnored var onCancel: () -> Void = {}

    @ObservationIgnored private var session: VaultSession?
    @ObservationIgnored private var serviceIdentifiers: [String] = []
    @ObservationIgnored private var requestedItemID: UUID?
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

    /// `itemID` is set when the user picked a specific QuickType suggestion.
    func start(serviceIdentifiers: [String], itemID: UUID? = nil) async {
        self.serviceIdentifiers = serviceIdentifiers
        requestedItemID = itemID
        siteName = serviceIdentifiers.first.map { matcher?.registrableDomain(of: $0) ?? $0 } ?? ""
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

    func unlock(password: String) async -> String? {
        await unlock { try await $0.unlock(password: password) }
    }

    func unlock(recoveryKey: String) async -> String? {
        await unlock { try await $0.unlock(recoveryKey: RecoveryKey(displayString: recoveryKey)) }
    }

    func unlockWithBiometrics() async -> String? {
        let message = await unlock { try await $0.unlockWithBiometrics(reason: "Unlock Encipher to fill your password") }
        if message != nil, let session {
            biometricStatus = (try? await session.biometricStatus()) ?? .unavailable
        }
        return message
    }

    var biometricOption: BiometricOption? {
        guard let kind = biometricStatus.availableKind else { return nil }
        return BiometricOption(kind: kind, autoPrompt: true) { [weak self] in
            await self?.unlockWithBiometrics()
        }
    }

    func select(_ item: VaultItem) {
        guard case .login(let login) = item.content else { return }
        onSelect(login.username, login.password)
    }

    private func unlock(_ body: (VaultSession) async throws -> Void) async -> String? {
        guard let session else { return "The vault isn't available." }
        do {
            try await body(session)
        } catch BiometricError.cancelled {
            return nil
        } catch {
            return UserMessage.for(error)
        }
        let items = (try? await session.items()) ?? []
        let logins = items.filter { if case .login = $0.content { true } else { false } }

        if let requestedItemID, let item = logins.first(where: { $0.id == requestedItemID }) {
            select(item)
            return nil
        }

        var seen = Set<UUID>()
        matches = serviceIdentifiers
            .flatMap { matcher?.logins(in: logins, matching: $0) ?? [] }
            .filter { seen.insert($0.id).inserted }
        allLogins = logins
        phase = .unlocked
        return nil
    }

    private static func username(of item: VaultItem) -> String {
        if case .login(let login) = item.content { return login.username }
        return ""
    }
}
