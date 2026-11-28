import CryptoKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation

public enum VaultSessionError: Error, Equatable, Sendable {
    case locked
    case noVault
    case vaultAlreadyExists
    case itemNotFound(UUID)
    case passwordTooShort(minimum: Int)
    case undecryptableItemsPresent
    case biometricsUnavailable
    case passwordRequired(PasswordRequiredReason)
}

/// Owns the vault key and the decrypted items while unlocked; everything is dropped on lock.
public actor VaultSession {
    public enum State: Equatable, Sendable {
        case noVault
        case locked
        case unlocked
    }

    public static let minimumPasswordLength = 10
    static let passwordHistoryLimit = 20

    struct Unlocked {
        var header: VaultHeader
        var vaultKey: SymmetricKey
        var items: [UUID: VaultItem]
        var undecryptable: Set<UUID>
        var lastActivity: Date
        /// When the master password or recovery key was last entered (biometric unlocks carry it over).
        var lastPasswordUnlockAt: Date
    }

    private let database: VaultDatabase
    private let kdfPolicy: KDFPolicy
    private let makeKDFParams: @Sendable () throws -> KDFParams
    let biometrics: BiometricConfiguration?
    var unlocked: Unlocked?
    private var autoLockTask: Task<Void, Never>?
    private let stateContinuation: AsyncStream<State>.Continuation

    /// nil disables idle auto-lock.
    public private(set) var autoLockInterval: TimeInterval?
    public nonisolated let stateChanges: AsyncStream<State>

    public init(
        database: VaultDatabase,
        autoLockInterval: TimeInterval? = 300,
        kdfPolicy: KDFPolicy = .production,
        biometrics: BiometricConfiguration? = nil,
        makeKDFParams: @escaping @Sendable () throws -> KDFParams = { try KDFParams.generateDefault() }
    ) {
        self.database = database
        self.autoLockInterval = autoLockInterval
        self.kdfPolicy = kdfPolicy
        self.biometrics = biometrics
        self.makeKDFParams = makeKDFParams
        (stateChanges, stateContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        autoLockTask?.cancel()
        stateContinuation.finish()
    }

    public func state() throws -> State {
        if unlocked != nil { return .unlocked }
        return try database.headers().isEmpty ? .noVault : .locked
    }

    public func setAutoLockInterval(_ interval: TimeInterval?) {
        autoLockInterval = interval
    }

    // MARK: Lifecycle

    /// Creates the vault and leaves it unlocked. The recovery key must be shown to the user now;
    /// it cannot be recovered later.
    public func createVault(password: String, now: Date = Date()) throws -> RecoveryKey {
        guard try database.headers().isEmpty else { throw VaultSessionError.vaultAlreadyExists }
        try Self.checkStrength(password)
        let vault = try VaultKeyring.createVault(
            password: SecretBytes(password: password), kdfParams: makeKDFParams(), policy: kdfPolicy
        )
        try database.saveHeader(vault.header, now: now)
        unlocked = Unlocked(
            header: vault.header, vaultKey: vault.vaultKey, items: [:], undecryptable: [],
            lastActivity: now, lastPasswordUnlockAt: now
        )
        stateContinuation.yield(.unlocked)
        return vault.recoveryKey
    }

    public func unlock(password: String, now: Date = Date()) throws {
        let header = try currentHeader()
        let key = try VaultKeyring.unlock(header, password: SecretBytes(password: password), policy: kdfPolicy)
        try open(header: header, key: key, now: now, lastPasswordUnlockAt: now)
        refreshBiometricEnrollment(now: now)
    }

    public func unlock(recoveryKey: RecoveryKey, now: Date = Date()) throws {
        let header = try currentHeader()
        try open(header: header, key: VaultKeyring.unlock(header, recoveryKey: recoveryKey), now: now, lastPasswordUnlockAt: now)
        refreshBiometricEnrollment(now: now)
    }

    public func lock() {
        guard unlocked != nil else { return }
        unlocked = nil
        stateContinuation.yield(.locked)
    }

    // MARK: Auto-lock

    public func recordActivity(now: Date = Date()) {
        unlocked?.lastActivity = now
    }

    /// Locks if idle for longer than `autoLockInterval`. Returns whether it locked.
    @discardableResult
    public func enforceAutoLock(now: Date = Date()) -> Bool {
        guard let session = unlocked, let interval = autoLockInterval,
              now.timeIntervalSince(session.lastActivity) >= interval
        else { return false }
        lock()
        return true
    }

    public func startAutoLockMonitor(checkEvery period: Duration = .seconds(5)) {
        autoLockTask?.cancel()
        autoLockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: period)
                await self?.enforceAutoLock()
            }
        }
    }

    // MARK: Items

    public func items() throws -> [VaultItem] {
        try requireUnlocked().items.values.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    public func item(id: UUID) throws -> VaultItem {
        guard let item = try requireUnlocked().items[id] else { throw VaultSessionError.itemNotFound(id) }
        return item
    }

    /// Items that are stored but could not be decrypted (corrupt, or sealed with a key this
    /// device doesn't have yet). Surfaced so the UI can say so rather than hide them silently.
    public func undecryptableItemIDs() throws -> Set<UUID> {
        try requireUnlocked().undecryptable
    }

    /// Every whitespace-separated term must match a searchable field (case- and accent-insensitive).
    public func search(_ query: String) throws -> [VaultItem] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let all = try items()
        guard !terms.isEmpty else { return all }
        return all.filter { item in
            let fields = Self.searchableFields(item)
            return terms.allSatisfy { term in
                fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
    }

    /// Adds or updates an item. A changed login password is moved into the item's history.
    @discardableResult
    public func save(_ item: VaultItem, now: Date = Date()) throws -> VaultItem {
        var session = try requireUnlocked()
        let now = now.roundedToMilliseconds
        var updated = item
        updated.createdAt = item.createdAt.roundedToMilliseconds
        if let existing = session.items[item.id] {
            updated.createdAt = existing.createdAt
            if case .login(let old) = existing.content, case .login(let new) = item.content,
               old.password != new.password, !old.password.isEmpty {
                updated.passwordHistory.append(PasswordHistoryEntry(password: old.password, retiredAt: now))
                updated.passwordHistory = Array(updated.passwordHistory.suffix(Self.passwordHistoryLimit))
            }
        }
        updated.modifiedAt = now
        let record = try ItemCodec.seal(
            updated, vaultID: session.header.vaultID, keyVersion: session.header.keyVersion, vaultKey: session.vaultKey
        )
        try database.saveItem(record, now: now)
        session.items[updated.id] = updated
        session.lastActivity = now
        unlocked = session
        return updated
    }

    public func delete(id: UUID, now: Date = Date()) throws {
        var session = try requireUnlocked()
        guard session.items[id] != nil else { throw VaultSessionError.itemNotFound(id) }
        try database.deleteItem(itemID: id, now: now)
        session.items[id] = nil
        session.lastActivity = now
        unlocked = session
    }

    /// Re-reads storage after sync applied remote changes. If the vault key was rotated on
    /// another device, this device's key is stale, so the session locks.
    public func reload() throws {
        let session = try requireUnlocked()
        let header = try currentHeader()
        guard header.keyVersion == session.header.keyVersion,
              (try? VaultKeyring.verifyVaultKey(session.vaultKey, against: header)) != nil
        else {
            lock()
            return
        }
        try open(header: header, key: session.vaultKey, now: session.lastActivity, lastPasswordUnlockAt: session.lastPasswordUnlockAt)
    }

    // MARK: Credentials

    /// Requires the current password even though the vault is unlocked, so someone at an
    /// unattended unlocked device can't take over the vault.
    public func changePassword(current: String, new: String) throws {
        let session = try requireUnlocked()
        try Self.checkStrength(new)
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: current), policy: kdfPolicy)
        let header = try VaultKeyring.changePassword(
            session.header, vaultKey: session.vaultKey, newPassword: SecretBytes(password: new),
            newKDFParams: makeKDFParams(), policy: kdfPolicy
        )
        try database.saveHeader(header)
        unlocked?.header = header
    }

    /// Replaces the recovery key; the old one stops working. Requires the master password so an
    /// unattended unlocked device can't be used to take over recovery.
    public func regenerateRecoveryKey(password: String) throws -> RecoveryKey {
        let session = try requireUnlocked()
        _ = try VaultKeyring.unlock(session.header, password: SecretBytes(password: password), policy: kdfPolicy)
        let (header, recoveryKey) = try VaultKeyring.regenerateRecoveryKey(session.header, vaultKey: session.vaultKey)
        try database.saveHeader(header)
        unlocked?.header = header
        return recoveryKey
    }

    /// New vault key and recovery key; every item is re-encrypted. For when the master password
    /// or a device may have been compromised. Other devices must unlock again afterwards.
    public func rotateVaultKey(password: String, now: Date = Date()) throws -> RecoveryKey {
        let session = try requireUnlocked()
        // Items we can't decrypt can't be re-encrypted; rotating now would orphan them.
        guard session.undecryptable.isEmpty else { throw VaultSessionError.undecryptableItemsPresent }
        let rotated = try VaultKeyring.rotateVaultKey(
            session.header, currentVaultKey: session.vaultKey, password: SecretBytes(password: password),
            newKDFParams: makeKDFParams(), policy: kdfPolicy
        )
        let records = try session.items.values.map {
            try ItemCodec.seal($0, vaultID: rotated.header.vaultID, keyVersion: rotated.header.keyVersion, vaultKey: rotated.vaultKey)
        }
        try database.saveRotation(header: rotated.header, items: records, now: now)
        unlocked = Unlocked(
            header: rotated.header, vaultKey: rotated.vaultKey, items: session.items, undecryptable: [],
            lastActivity: now, lastPasswordUnlockAt: now
        )
        refreshBiometricEnrollment(now: now)
        return rotated.recoveryKey
    }

    // MARK: Internal

    func currentHeader() throws -> VaultHeader {
        guard let header = try database.headers().first else { throw VaultSessionError.noVault }
        return header
    }

    func requireUnlocked() throws -> Unlocked {
        guard let unlocked else { throw VaultSessionError.locked }
        return unlocked
    }

    func open(header: VaultHeader, key: SymmetricKey, now: Date, lastPasswordUnlockAt: Date) throws {
        try resolveSyncConflicts(header: header, key: key, now: now)
        var items: [UUID: VaultItem] = [:]
        var undecryptable = Set<UUID>()
        for record in try database.items(vaultID: header.vaultID) {
            if record.keyVersion == header.keyVersion, let item = try? ItemCodec.open(record, vaultKey: key) {
                items[item.id] = item
            } else {
                undecryptable.insert(record.itemID)
            }
        }
        let wasUnlocked = unlocked != nil
        unlocked = Unlocked(
            header: header, vaultKey: key, items: items, undecryptable: undecryptable,
            lastActivity: now, lastPasswordUnlockAt: lastPasswordUnlockAt
        )
        if !wasUnlocked {
            stateContinuation.yield(.unlocked)
        }
    }

    private enum DecryptedVersion {
        case item(VaultItem)
        case deleted

        var item: VaultItem? {
            if case .item(let item) = self { item } else { nil }
        }
    }

    /// Merges items edited both here and on another device. Needs the vault key, so it runs
    /// whenever the vault is opened. Versions this key can't read are left for later.
    private func resolveSyncConflicts(header: VaultHeader, key: SymmetricKey, now: Date) throws {
        for conflict in try database.conflicts(vaultID: header.vaultID) {
            guard let remote = Self.decrypt(conflict.server, header: header, key: key) else { continue }
            let local: DecryptedVersion
            if let localRecord = conflict.local {
                guard let decrypted = Self.decrypt(localRecord, header: header, key: key) else { continue }
                local = decrypted
            } else {
                local = .deleted
            }
            let itemID = conflict.server.itemID
            let resolved = try ItemMerger.merge(local: local.item, remote: remote.item).map {
                try ItemCodec.seal($0, vaultID: header.vaultID, keyVersion: header.keyVersion, vaultKey: key)
            } ?? .tombstone(itemID: itemID, vaultID: header.vaultID, keyVersion: header.keyVersion)
            try database.resolveConflict(itemID: itemID, resolved: resolved, now: now)
        }
    }

    private static func decrypt(_ record: EncryptedItemRecord, header: VaultHeader, key: SymmetricKey) -> DecryptedVersion? {
        if record.isDeleted { return .deleted }
        guard record.keyVersion == header.keyVersion, let item = try? ItemCodec.open(record, vaultKey: key) else { return nil }
        return .item(item)
    }

    private static func checkStrength(_ password: String) throws {
        guard password.count >= minimumPasswordLength else {
            throw VaultSessionError.passwordTooShort(minimum: minimumPasswordLength)
        }
    }

    private static func searchableFields(_ item: VaultItem) -> [String] {
        var fields = [item.title] + item.tags
        switch item.content {
        case .login(let login):
            fields.append(login.username)
            fields += login.urls.map(\.value)
        case .passkey(let passkey):
            fields += [passkey.relyingPartyID, passkey.username]
        case .card(let card):
            fields.append(card.cardholderName)
        case .identity(let identity):
            fields += [identity.fullName, identity.email]
        case .secureNote:
            break
        }
        return fields
    }
}
