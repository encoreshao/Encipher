import EncipherModels
import Foundation

/// Logins whose password should be changed. Worked out on the device from the unlocked items.
public struct PasswordHealth: Equatable, Sendable {
    /// Most urgent first.
    public enum Finding: String, CaseIterable, Sendable {
        case reused, weak, old
    }

    public static let oldAge: TimeInterval = 365 * 24 * 60 * 60

    public private(set) var findings: [UUID: Set<Finding>] = [:]

    public init() {}

    public init(items: [VaultItem], now: Date = Date()) {
        let logins = items.compactMap { item -> (item: VaultItem, password: String)? in
            guard item.trashedAt == nil, case .login(let login) = item.content, !login.password.isEmpty else { return nil }
            return (item, login.password.precomposedStringWithCanonicalMapping)
        }
        let uses = Dictionary(grouping: logins, by: \.password).mapValues(\.count)
        for (item, password) in logins {
            var found: Set<Finding> = []
            if uses[password, default: 0] > 1 { found.insert(.reused) }
            if PasswordStrength.bits(of: password) < PasswordStrength.weakBits { found.insert(.weak) }
            let changedAt = item.passwordHistory.map(\.retiredAt).max() ?? item.createdAt
            if now.timeIntervalSince(changedAt) > Self.oldAge { found.insert(.old) }
            found.subtract(item.ignoredWarnings.compactMap(Finding.init(rawValue:)))
            if !found.isEmpty { findings[item.id] = found }
        }
    }
}
