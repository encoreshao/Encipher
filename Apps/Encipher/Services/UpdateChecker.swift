import EncipherUtilities
import Foundation
import Observation

/// Looks for a newer version on the App Store, when asked or, if turned on, once a day.
@MainActor
@Observable
final class UpdateChecker {
    enum Status: Equatable {
        case idle
        case checking
        case finished
        case notListed
        case failed
    }

    private static let enabledKey = "checksForUpdates"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let latestKey = "latestRelease"
    private static let dismissedKey = "dismissedUpdateVersion"
    private static let interval: TimeInterval = 24 * 60 * 60

    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    private(set) var isAutomatic = UserDefaults.standard.bool(forKey: UpdateChecker.enabledKey)
    private(set) var status = Status.idle
    private var latest = UserDefaults.standard.data(forKey: UpdateChecker.latestKey)
        .flatMap { try? JSONDecoder().decode(AppRelease.self, from: $0) }
    private var dismissedVersion = UserDefaults.standard.string(forKey: UpdateChecker.dismissedKey)
    @ObservationIgnored private let urlSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    var available: AppRelease? {
        guard let latest, latest.isNewer(than: Self.currentVersion) else { return nil }
        return latest
    }

    /// What the vault list announces: only with automatic checks on, and until dismissed.
    var announced: AppRelease? {
        isAutomatic && available?.version != dismissedVersion ? available : nil
    }

    func setAutomatic(_ enabled: Bool) async {
        isAutomatic = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        await checkIfDue()
    }

    func checkIfDue() async {
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard isAutomatic, abs(last.timeIntervalSinceNow) >= Self.interval else { return }
        await check()
    }

    func check() async {
        guard status != .checking else { return }
        status = .checking
        do {
            #if os(macOS)
            let isMac = true
            #else
            let isMac = false
            #endif
            latest = try await AppRelease.latest(bundleID: Bundle.main.bundleIdentifier ?? "", isMac: isMac) { [urlSession] in
                try await urlSession.data(for: $0)
            }
            UserDefaults.standard.set(try JSONEncoder().encode(latest), forKey: Self.latestKey)
            UserDefaults.standard.set(Date.now, forKey: Self.lastCheckKey)
            status = latest == nil ? .notListed : .finished
        } catch {
            status = .failed
        }
    }

    func dismissAnnouncement() {
        dismissedVersion = available?.version
        UserDefaults.standard.set(dismissedVersion, forKey: Self.dismissedKey)
    }
}
