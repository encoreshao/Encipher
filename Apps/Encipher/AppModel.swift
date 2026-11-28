import EncipherCrypto
import EncipherModels
import EncipherStorage
import EncipherVault
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case loading
        case noVault
        case locked
        case unlocked
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var items: [VaultItem] = []
    private(set) var undecryptableCount = 0
    private(set) var biometricStatus: BiometricStatus = .unavailable
    private(set) var availableBiometry: BiometryKind = .none
    var searchText = "" {
        didSet { Task { await refreshItems() } }
    }
    /// Shown once after the vault is created, before anything else.
    var pendingRecoveryKey: String?

    @ObservationIgnored private var session: VaultSession?
    @ObservationIgnored private var lockTriggers: LockTriggers?
    @ObservationIgnored private let indexer = CredentialIdentityIndexer()

    func start() async {
        guard session == nil else { return }
        do {
            let session = try VaultEnvironment.makeSession()
            self.session = session
            listen(to: session)
            await session.startAutoLockMonitor()
            lockTriggers = LockTriggers { [weak self] in
                Task { await self?.lock() }
            }
            availableBiometry = session.availableBiometry()
            await refreshBiometricStatus()
            phase = Self.phase(for: try await session.state())
        } catch {
            phase = .failed(UserMessage.for(error))
        }
    }

    // MARK: Vault lifecycle

    func createVault(password: String) async -> String? {
        await perform { session in
            let recoveryKey = try await session.createVault(password: password)
            self.pendingRecoveryKey = recoveryKey.displayString
        }
    }

    func unlock(password: String) async -> String? {
        await perform { try await $0.unlock(password: password) }
    }

    func unlock(recoveryKey: String) async -> String? {
        await perform { try await $0.unlock(recoveryKey: RecoveryKey(displayString: recoveryKey)) }
    }

    func unlockWithBiometrics() async -> String? {
        guard let session else { return nil }
        do {
            try await session.unlockWithBiometrics(reason: "Unlock your Encipher vault")
            return nil
        } catch BiometricError.cancelled {
            return nil
        } catch {
            await refreshBiometricStatus()
            return UserMessage.for(error)
        }
    }

    func setBiometricsEnabled(_ enabled: Bool) async -> String? {
        let message = await perform { session in
            if enabled {
                try await session.enableBiometrics()
            } else {
                try await session.disableBiometrics()
            }
        }
        await refreshBiometricStatus()
        return message
    }

    var biometricOption: BiometricOption? {
        guard let kind = biometricStatus.availableKind else { return nil }
        #if os(iOS)
        let autoPrompt = true
        #else
        let autoPrompt = false
        #endif
        return BiometricOption(kind: kind, autoPrompt: autoPrompt) { [weak self] in
            await self?.unlockWithBiometrics()
        }
    }

    func lock() async {
        await session?.lock()
    }

    func recordActivity() {
        Task { await session?.recordActivity() }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        #if os(iOS)
        switch phase {
        case .background:
            Task { await lock() }
            VaultDatabase.suspend()
        case .active:
            VaultDatabase.resume()
        default:
            break
        }
        #endif
    }

    // MARK: Items

    func save(_ item: VaultItem) async -> String? {
        await perform { session in
            try await session.save(item)
            await self.refreshItems()
            await self.reindex()
        }
    }

    func delete(id: UUID) async -> String? {
        await perform { session in
            try await session.delete(id: id)
            await self.refreshItems()
            await self.reindex()
        }
    }

    // MARK: Private

    private func perform(_ body: (VaultSession) async throws -> Void) async -> String? {
        guard let session else { return "The vault isn't open yet." }
        do {
            try await body(session)
            return nil
        } catch {
            return UserMessage.for(error)
        }
    }

    private func listen(to session: VaultSession) {
        Task { [weak self] in
            for await state in session.stateChanges {
                guard let self else { return }
                await self.refreshBiometricStatus()
                self.phase = Self.phase(for: state)
                if state == .unlocked {
                    await self.refreshItems()
                    await self.reindex()
                } else {
                    self.items = []
                    self.undecryptableCount = 0
                }
            }
        }
    }

    private func refreshBiometricStatus() async {
        biometricStatus = (try? await session?.biometricStatus()) ?? .unavailable
    }

    private func refreshItems() async {
        guard let session else { return }
        items = (try? await session.search(searchText)) ?? []
        undecryptableCount = (try? await session.undecryptableItemIDs().count) ?? 0
    }

    private func reindex() async {
        guard let all = try? await session?.items() else { return }
        await indexer.update(with: all)
    }

    private static func phase(for state: VaultSession.State) -> Phase {
        switch state {
        case .noVault: .noVault
        case .locked: .locked
        case .unlocked: .unlocked
        }
    }
}
