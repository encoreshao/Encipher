import EncipherUtilities
import EncipherVault
import Foundation

/// Checks saved passwords against known breaches, only if the user turned that on. Answers are
/// cached on this device, encrypted with a key derived from the vault key.
@MainActor
@Observable
final class BreachChecker {
    private static let enabledKey = "checksBreaches"
    private static let cacheName = "breach-results"
    private static var cacheURL: URL? {
        try? VaultEnvironment.databaseURL().deletingLastPathComponent().appending(path: "BreachResults.sealed")
    }

    private(set) var isEnabled = UserDefaults.standard.bool(forKey: BreachChecker.enabledKey)
    /// Some passwords couldn't be checked, e.g. while offline.
    private(set) var didFail = false
    private(set) var results = BreachResults()

    @ObservationIgnored var session: VaultSession?
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled { deleteCache() }
    }

    /// Checks the passwords that are new or due again. Stops when cancelled, turned off or locked.
    func check(_ passwords: Set<String>) async {
        guard isEnabled, let session else { return }
        await load(from: session)
        var updated = results
        updated.keepOnly(passwords)
        var failed = false
        for password in passwords where updated.needsCheck(password, now: .now) {
            guard isEnabled, !Task.isCancelled else { return }
            do {
                let isBreached = try await BreachedPasswords.isBreached(password) { [urlSession] in try await urlSession.data(for: $0) }
                updated.record(password, isBreached: isBreached, at: .now)
            } catch {
                failed = true
                break
            }
        }
        // Sealing fails while locked, so nothing decrypted is kept after a lock.
        guard isEnabled, !Task.isCancelled,
              let data = try? JSONEncoder().encode(updated),
              let sealed = try? await session.sealLocalCache(data, name: Self.cacheName),
              isEnabled, !Task.isCancelled
        else { return }
        didFail = failed
        guard updated != results else { return }
        results = updated
        if let url = Self.cacheURL { try? sealed.write(to: url, options: .atomic) }
    }

    func clearMemory() {
        results = BreachResults()
        isLoaded = false
        didFail = false
    }

    func deleteCache() {
        clearMemory()
        if let url = Self.cacheURL { try? FileManager.default.removeItem(at: url) }
    }

    private func load(from session: VaultSession) async {
        guard !isLoaded, let url = Self.cacheURL, let sealed = try? Data(contentsOf: url),
              let data = try? await session.openLocalCache(sealed, name: Self.cacheName),
              let saved = try? JSONDecoder().decode(BreachResults.self, from: data)
        else { return }
        results = saved
        isLoaded = true
    }
}
