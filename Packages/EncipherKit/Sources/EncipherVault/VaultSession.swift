import CryptoKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import EncipherUtilities
import Foundation

public enum VaultSessionError: Error, Equatable, Sendable {
    case locked
    case noVault
    case vaultAlreadyExists
    case itemNotFound(UUID)
    case passwordTooShort(minimum: Int)
    case passwordTooWeak
    case undecryptableItemsPresent
    case biometricsUnavailable
    case passwordRequired(PasswordRequiredReason)
    /// The password entered is the old one; it was changed on another device.
    case passwordChangedOnAnotherDevice
    /// The credentials entered only open the key this device had before another one replaced it.
    case vaultKeyReplaced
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
        /// The main vault's items, including the `.vault` profiles that hold the other vaults' keys.
        var items: [UUID: VaultItem]
        var undecryptable: Set<UUID>
        var lastActivity: Date
        /// When the master password or recovery key was last entered (biometric unlocks carry it over).
        var lastPasswordUnlockAt: Date
        var others: [UUID: OtherVault] = [:]
    }

    /// An additional vault: its own key and iCloud zone, opened with the main vault.
    struct OtherVault {
        var profile: VaultProfile
        var key: SymmetricKey
        var items: [UUID: VaultItem]
        var undecryptable: Set<UUID>
    }

    /// Additional vaults have a single random key that never changes; the number only feeds the AAD.
    static let otherVaultKeyVersion = 1

    let database: VaultDatabase
    let kdfPolicy: KDFPolicy
    let makeKDFParams: @Sendable () throws -> KDFParams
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
        try database.pinVault(vault.header.vaultID)
        unlocked = Unlocked(
            header: vault.header, vaultKey: vault.vaultKey, items: [:], undecryptable: [],
            lastActivity: now, lastPasswordUnlockAt: now
        )
        stateContinuation.yield(.unlocked)
        return vault.recoveryKey
    }

    /// `keepingThisDevicesKey` discards a replacement key from sync that these credentials don't open.
    public func unlock(password: String, keepingThisDevicesKey: Bool = false, now: Date = Date()) throws {
        let secret = SecretBytes(password: password)
        let (header, key) = try unlockHeader(keepingThisDevicesKey: keepingThisDevicesKey) { try VaultKeyring.unlock($0, password: secret, policy: kdfPolicy) }
        try carryOverOldKeyItems(header: header, key: key, password: secret, now: now)
        try open(header: header, key: key, now: now, lastPasswordUnlockAt: now)
        refreshBiometricEnrollment(now: now)
    }

    public func unlock(recoveryKey: RecoveryKey, keepingThisDevicesKey: Bool = false, now: Date = Date()) throws {
        let (header, key) = try unlockHeader(keepingThisDevicesKey: keepingThisDevicesKey) { try VaultKeyring.unlock($0, recoveryKey: recoveryKey) }
        try carryOverOldKeyItems(header: header, key: key, password: nil, now: now)
        try open(header: header, key: key, now: now, lastPasswordUnlockAt: now)
        refreshBiometricEnrollment(now: now)
    }

    /// A header received from sync can't be verified while locked. Try it first; if it fails
    /// but the last trusted header works, the new one was either a genuine password change made
    /// elsewhere (it verifies with the vault key, so the old password is refused) or a forgery
    /// (it doesn't, so the trusted header is restored). A header with a newer key can't be told
    /// apart from a forgery by the old key, so only the user can choose to discard it.
    private func unlockHeader(
        keepingThisDevicesKey: Bool, _ attempt: (VaultHeader) throws -> SymmetricKey
    ) throws -> (VaultHeader, SymmetricKey) {
        let header = try currentHeader()
        do {
            let key = try attempt(header)
            try database.confirmHeader(vaultID: header.vaultID)
            try database.pinVault(header.vaultID)
            return (header, key)
        } catch {
            guard let previous = try database.previousHeader(vaultID: header.vaultID),
                  let key = try? attempt(previous)
            else { throw error }
            if (try? VaultKeyring.verifyVaultKey(key, against: header)) != nil {
                throw VaultSessionError.passwordChangedOnAnotherDevice
            }
            guard header.keyVersion == previous.keyVersion || keepingThisDevicesKey else {
                throw VaultSessionError.vaultKeyReplaced
            }
            try database.restorePreviousHeader(vaultID: header.vaultID)
            try database.pinVault(header.vaultID)
            return (previous, key)
        }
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

    /// Every live item in every vault, by title. Vault profiles and Recently Deleted are left out.
    public func items() throws -> [VaultItem] {
        let session = try requireUnlocked()
        let all = session.items.values.filter { $0.vaultProfile == nil } + session.others.values.flatMap(\.items.values)
        return Self.sorted(all.filter { $0.trashedAt == nil })
    }

    public func items(inVault vaultID: UUID) throws -> [VaultItem] {
        let session = try requireUnlocked()
        if vaultID == session.header.vaultID {
            return Self.sorted(session.items.values.filter { $0.vaultProfile == nil && $0.trashedAt == nil })
        }
        guard let other = session.others[vaultID] else { throw VaultSessionError.noVault }
        return Self.sorted(other.items.values.filter { $0.trashedAt == nil })
    }

    public func item(id: UUID) throws -> VaultItem {
        let session = try requireUnlocked()
        if let item = session.items[id], item.vaultProfile == nil { return item }
        for other in session.others.values {
            if let item = other.items[id] { return item }
        }
        throw VaultSessionError.itemNotFound(id)
    }

    /// Which vault an item is in.
    public func vaultID(ofItem id: UUID) throws -> UUID {
        let session = try requireUnlocked()
        if session.items[id] != nil { return session.header.vaultID }
        if let other = session.others.values.first(where: { $0.items[id] != nil }) { return other.profile.vaultID }
        throw VaultSessionError.itemNotFound(id)
    }

    /// Items that are stored but could not be decrypted (corrupt, or sealed with a key this
    /// device doesn't have yet). Surfaced so the UI can say so rather than hide them silently.
    public func undecryptableItemIDs() throws -> Set<UUID> {
        let session = try requireUnlocked()
        return session.others.values.reduce(session.undecryptable) { $0.union($1.undecryptable) }
    }

    private static func sorted(_ items: [VaultItem]) -> [VaultItem] {
        items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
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
    /// An existing item stays in its vault; a new one goes to `vaultID`, or the main vault.
    @discardableResult
    public func save(_ item: VaultItem, inVault vaultID: UUID? = nil, now: Date = Date()) throws -> VaultItem {
        var session = try requireUnlocked()
        let target = (try? self.vaultID(ofItem: item.id)) ?? vaultID ?? session.header.vaultID
        guard target == session.header.vaultID || item.vaultProfile == nil else { throw VaultSessionError.noVault }
        let now = now.roundedToMilliseconds
        let current = target == session.header.vaultID ? session.items : session.others[target]?.items
        guard let current else { throw VaultSessionError.noVault }
        var updated = item
        updated.createdAt = item.createdAt.roundedToMilliseconds
        updated.revision = max(item.revision, current[item.id]?.revision ?? 0) + 1
        if let existing = current[item.id] {
            updated.createdAt = existing.createdAt
            if case .login(let old) = existing.content, case .login(let new) = item.content,
               old.password != new.password, !old.password.isEmpty {
                updated.ignoredWarnings = []
                updated.passwordHistory.append(PasswordHistoryEntry(password: old.password, retiredAt: now))
                updated.passwordHistory = Array(updated.passwordHistory.suffix(Self.passwordHistoryLimit))
            }
        }
        updated.modifiedAt = now
        let (keyVersion, key) = try sealingKey(for: target, in: session)
        let record = try ItemCodec.seal(updated, vaultID: target, keyVersion: keyVersion, vaultKey: key)
        try database.saveItem(record, now: now)
        if target == session.header.vaultID {
            session.items[updated.id] = updated
        } else {
            session.others[target]?.items[updated.id] = updated
        }
        session.lastActivity = now
        unlocked = session
        return updated
    }

    public func delete(id: UUID, now: Date = Date()) throws {
        var session = try requireUnlocked()
        let vaultID = try self.vaultID(ofItem: id)
        let isMain = vaultID == session.header.vaultID
        guard let existing = isMain ? session.items[id] : session.others[vaultID]?.items[id] else {
            throw VaultSessionError.itemNotFound(id)
        }
        let (keyVersion, key) = try sealingKey(for: vaultID, in: session)
        let tombstone = try ItemCodec.sealTombstone(
            itemID: id, vaultID: vaultID, keyVersion: keyVersion,
            revision: existing.revision + 1, deletedAt: now.roundedToMilliseconds, vaultKey: key
        )
        try database.saveItem(tombstone, now: now)
        if isMain {
            session.items[id] = nil
        } else {
            session.others[vaultID]?.items[id] = nil
        }
        session.lastActivity = now
        unlocked = session
    }

    /// Moves an item to another vault. It gets a new ID there (records are keyed by item), and
    /// the old one is deleted so other devices drop it too.
    @discardableResult
    public func moveItem(id: UUID, toVault vaultID: UUID, now: Date = Date()) throws -> VaultItem {
        guard try self.vaultID(ofItem: id) != vaultID else { return try item(id: id) }
        var moved = try item(id: id).withNewID()
        moved.folder = nil
        let copy = try save(moved, inVault: vaultID, now: now)
        try delete(id: id, now: now)
        return copy
    }

    private func sealingKey(for vaultID: UUID, in session: Unlocked) throws -> (keyVersion: Int, key: SymmetricKey) {
        if vaultID == session.header.vaultID { return (session.header.keyVersion, session.vaultKey) }
        guard let other = session.others[vaultID] else { throw VaultSessionError.noVault }
        return (Self.otherVaultKeyVersion, other.key)
    }

    // MARK: Vaults

    public struct VaultSummary: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let name: String
        public let colorIndex: Int
        public let website: String?
        public let logoURL: String?
        public let sortOrder: Int?
        public let isMain: Bool
        public let itemCount: Int
    }

    /// In the user's order; vaults without a position come last, the main one first and the others by name.
    public func vaults() throws -> [VaultSummary] {
        let session = try requireUnlocked()
        let mainProfile = profile(for: session.header.vaultID, in: session)
        let main = VaultSummary(
            id: session.header.vaultID, name: mainProfile?.name ?? Self.defaultMainVaultName,
            colorIndex: mainProfile?.colorIndex ?? 0, website: mainProfile?.website, logoURL: mainProfile?.logoURL,
            sortOrder: mainProfile?.sortOrder, isMain: true,
            itemCount: session.items.values.filter { $0.vaultProfile == nil && $0.trashedAt == nil }.count
        )
        let others = session.others.values
            .map {
                VaultSummary(
                    id: $0.profile.vaultID, name: $0.profile.name, colorIndex: $0.profile.colorIndex,
                    website: $0.profile.website, logoURL: $0.profile.logoURL, sortOrder: $0.profile.sortOrder, isMain: false,
                    itemCount: $0.items.values.filter { $0.trashedAt == nil }.count
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return ([main] + others).enumerated()
            .sorted { ($0.element.sortOrder ?? .max, $0.offset) < ($1.element.sortOrder ?? .max, $1.offset) }
            .map(\.element)
    }

    public static let defaultMainVaultName = "Personal"

    /// Creates an empty vault with its own random key. The key is stored, encrypted, in the main
    /// vault, so every device that can open the main vault can open this one.
    @discardableResult
    public func addVault(named name: String, colorIndex: Int, website: String? = nil, logoURL: String? = nil, now: Date = Date()) throws -> UUID {
        let session = try requireUnlocked()
        let vaultID = UUID()
        let key = SymmetricKey(size: .bits256)
        let profile = VaultProfile(
            vaultID: vaultID, name: name, colorIndex: colorIndex, website: website, logoURL: logoURL,
            key: key.withUnsafeBytes { Data($0) }
        )
        try save(VaultItem(title: name, content: .vault(profile)), inVault: session.header.vaultID, now: now)
        unlocked?.others[vaultID] = OtherVault(profile: profile, key: key, items: [:], undecryptable: [])
        return vaultID
    }

    public func updateVault(_ vaultID: UUID, name: String, colorIndex: Int, website: String? = nil, logoURL: String? = nil, now: Date = Date()) throws {
        try updateProfile(of: vaultID, now: now) {
            $0.name = name
            $0.colorIndex = colorIndex
            $0.website = website
            $0.logoURL = logoURL
        }
    }

    public func setVaultOrder(_ vaultIDs: [UUID], now: Date = Date()) throws {
        let current = Dictionary(uniqueKeysWithValues: try vaults().map { ($0.id, $0.sortOrder) })
        for (index, vaultID) in vaultIDs.enumerated() {
            guard let sortOrder = current[vaultID], sortOrder != index else { continue }
            try updateProfile(of: vaultID, now: now) { $0.sortOrder = index }
        }
    }

    func updateProfile(of vaultID: UUID, now: Date, change: (inout VaultProfile) -> Void) throws {
        let session = try requireUnlocked()
        if var item = session.items.values.first(where: { $0.vaultProfile?.vaultID == vaultID }), var profile = item.vaultProfile {
            change(&profile)
            item.title = profile.name
            item.content = .vault(profile)
            try save(item, now: now)
            unlocked?.others[vaultID]?.profile = profile
        } else if vaultID == session.header.vaultID {
            var profile = VaultProfile(vaultID: vaultID, name: Self.defaultMainVaultName, colorIndex: 0, key: nil)
            change(&profile)
            try save(VaultItem(title: profile.name, content: .vault(profile)), inVault: vaultID, now: now)
        } else {
            throw VaultSessionError.noVault
        }
    }

    /// Deletes an additional vault and everything in it, here and (through sync) everywhere.
    /// The main vault can't be removed this way.
    public func removeVault(_ vaultID: UUID, now: Date = Date()) throws {
        let session = try requireUnlocked()
        guard vaultID != session.header.vaultID, session.others[vaultID] != nil else { throw VaultSessionError.noVault }
        for item in session.items.values where item.vaultProfile?.vaultID == vaultID {
            try delete(id: item.id, now: now)
        }
        try database.deleteVault(vaultID)
        unlocked?.others[vaultID] = nil
    }

    /// An additional vault's iCloud zone is gone. The local copy is dropped only once the vault's
    /// profile is gone too, which shows that it was removed on purpose. Never touches the main vault.
    public func zoneRemoved(vaultID: UUID) throws {
        guard try vaultID != currentHeader().vaultID else { return }
        try database.markZoneRemoved(vaultID: vaultID)
        try dropRemovedVaults()
    }

    /// Vaults whose iCloud data disappeared although nobody removed them: the user decides what to do.
    public func vaultsMissingFromICloud() throws -> [VaultSummary] {
        let removed = Set(try database.vaultsWithRemovedZone())
        return try vaults().filter { !$0.isMain && removed.contains($0.id) }
    }

    private func dropRemovedVaults() throws {
        // A profile that can't be read yet doesn't mean the vault was removed.
        guard let session = unlocked, session.undecryptable.isEmpty,
              try database.conflicts(vaultID: session.header.vaultID).isEmpty
        else { return }
        for vaultID in try database.vaultsWithRemovedZone()
        where vaultID != session.header.vaultID && profile(for: vaultID, in: session) == nil {
            try database.deleteVault(vaultID)
            unlocked?.others[vaultID] = nil
        }
    }

    func profile(for vaultID: UUID, in session: Unlocked) -> VaultProfile? {
        session.items.values.compactMap(\.vaultProfile).first { $0.vaultID == vaultID }
    }

    /// Re-reads storage after sync delivered changes. A new header with the same key version is
    /// verified with the vault key (and dropped if forged); if the key was rotated on another
    /// device, this device's key is stale, so the session locks.
    public func reload() throws {
        let session = try requireUnlocked()
        var header = try currentHeader()
        if header != session.header {
            guard header.keyVersion == session.header.keyVersion else {
                lock()
                return
            }
            if (try? VaultKeyring.verifyVaultKey(session.vaultKey, against: header)) != nil {
                try database.confirmHeader(vaultID: header.vaultID)
            } else {
                try database.restorePreviousHeader(vaultID: header.vaultID)
                header = session.header
            }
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
        let tombstones = try database.items(vaultID: session.header.vaultID, includeDeleted: true)
            .filter(\.isDeleted)
            .compactMap { record -> EncryptedItemRecord? in
                guard case .tombstone(let tombstone)? = try? ItemCodec.openAny(record, vaultKey: session.vaultKey) else { return nil }
                return try ItemCodec.sealTombstone(
                    itemID: record.itemID, vaultID: rotated.header.vaultID, keyVersion: rotated.header.keyVersion,
                    revision: tombstone.revision, deletedAt: tombstone.deletedAt, vaultKey: rotated.vaultKey
                )
            }
        try database.saveRotation(header: rotated.header, items: records + tombstones, now: now)
        unlocked = Unlocked(
            header: rotated.header, vaultKey: rotated.vaultKey, items: session.items, undecryptable: [],
            lastActivity: now, lastPasswordUnlockAt: now, others: session.others
        )
        refreshBiometricEnrollment(now: now)
        return rotated.recoveryKey
    }

    // MARK: Internal

    /// This device's vault: the pinned one once known, so a decoy vault injected through sync
    /// can't take its place.
    func currentHeader() throws -> VaultHeader {
        let headers = try database.headers()
        if let pinned = try database.pinnedVaultID() {
            guard let header = headers.first(where: { $0.vaultID == pinned }) else { throw VaultSessionError.noVault }
            return header
        }
        guard let header = headers.first else { throw VaultSessionError.noVault }
        return header
    }

    public func vaultID() -> UUID? {
        try? currentHeader().vaultID
    }

    /// Vaults on this device other than its own (e.g. the iCloud vault arriving after this
    /// device created one while offline).
    public func otherVaultIDs() throws -> [UUID] {
        let own = try? currentHeader().vaultID
        return try database.headers().map(\.vaultID).filter { $0 != own }
    }

    /// The vault was deleted from iCloud and the user chose not to keep it: remove it here.
    public func deleteLocalVault() throws {
        let header = try currentHeader()
        try? disableBiometrics()
        lock()
        try database.deleteVault(header.vaultID)
    }

    /// Moves every item into another vault found on this device (normally the one the user's
    /// other devices use), switches to it, and removes this device's vault. Returns what was
    /// imported and the ID of the removed vault, so its iCloud zone can be deleted too.
    public func combine(into otherVaultID: UUID, password: String, now: Date = Date()) throws -> (summary: ImportSummary, removedVaultID: UUID) {
        let session = try requireUnlocked()
        guard otherVaultID != session.header.vaultID, let target = try database.header(vaultID: otherVaultID) else {
            throw VaultSessionError.noVault
        }
        let key = try VaultKeyring.unlock(target, password: SecretBytes(password: password), policy: kdfPolicy)
        let carried = Array(session.items.values)
        let removedVaultID = session.header.vaultID

        try database.pinVault(otherVaultID)
        try database.confirmHeader(vaultID: otherVaultID)
        try open(header: target, key: key, now: now, lastPasswordUnlockAt: now)
        let summary = try importItems(carried, now: now)
        // Profiles hold the additional vaults' keys; carry them over so those vaults stay reachable.
        let known = Set(try requireUnlocked().items.values.compactMap(\.vaultProfile?.vaultID))
        for profile in carried.compactMap(\.vaultProfile) where profile.key != nil && !known.contains(profile.vaultID) {
            try save(VaultItem(title: profile.name, content: .vault(profile)), inVault: otherVaultID, now: now)
        }
        try open(header: target, key: key, now: now, lastPasswordUnlockAt: now)
        // The biometric enrollment wrapped the old vault's key.
        try? disableBiometrics()
        try database.deleteVault(removedVaultID)
        return (summary, removedVaultID)
    }

    /// Remote changes received but not yet applied because they couldn't be verified with
    /// this device's key (forged, corrupted, or sealed with a key rotated elsewhere).
    public func unverifiedRemoteChangeCount() throws -> Int {
        let session = try requireUnlocked()
        return try ([session.header.vaultID] + Array(session.others.keys)).reduce(0) { $0 + (try database.conflicts(vaultID: $1).count) }
    }

    func requireUnlocked() throws -> Unlocked {
        guard let unlocked else { throw VaultSessionError.locked }
        return unlocked
    }

    static let tombstoneRetention: TimeInterval = 90 * 24 * 60 * 60

    func open(header: VaultHeader, key: SymmetricKey, now: Date, lastPasswordUnlockAt: Date) throws {
        _ = try? database.pruneTombstones(olderThan: now.addingTimeInterval(-Self.tombstoneRetention))
        let (items, undecryptable) = try loadItems(vaultID: header.vaultID, keyVersion: header.keyVersion, key: key, now: now)
        var others: [UUID: OtherVault] = [:]
        for profile in items.values.compactMap(\.vaultProfile) where profile.vaultID != header.vaultID {
            guard let keyData = profile.key, keyData.count == 32 else { continue }
            let otherKey = SymmetricKey(data: keyData)
            let (otherItems, otherUndecryptable) = try loadItems(
                vaultID: profile.vaultID, keyVersion: Self.otherVaultKeyVersion, key: otherKey, now: now
            )
            others[profile.vaultID] = OtherVault(profile: profile, key: otherKey, items: otherItems, undecryptable: otherUndecryptable)
        }
        let wasUnlocked = unlocked != nil
        unlocked = Unlocked(
            header: header, vaultKey: key, items: items, undecryptable: undecryptable,
            lastActivity: now, lastPasswordUnlockAt: lastPasswordUnlockAt, others: others
        )
        try? dropRemovedVaults()
        try? purgeExpiredTrash(now: now)
        if !wasUnlocked {
            stateContinuation.yield(.unlocked)
        }
    }

    private func loadItems(vaultID: UUID, keyVersion: Int, key: SymmetricKey, now: Date) throws -> ([UUID: VaultItem], Set<UUID>) {
        try applyRemoteChanges(vaultID: vaultID, keyVersion: keyVersion, key: key, now: now)
        var items: [UUID: VaultItem] = [:]
        var undecryptable = Set<UUID>()
        for record in try database.items(vaultID: vaultID) {
            if record.keyVersion == keyVersion, let item = try? ItemCodec.open(record, vaultKey: key) {
                items[item.id] = item
            } else {
                undecryptable.insert(record.itemID)
            }
        }
        return (items, undecryptable)
    }

    /// Applies changes received from sync, which wait in the inbox until they can be decrypted
    /// and authenticated. Only verified versions are used: a newer revision replaces ours, an
    /// older one (stale or replayed) is refused and ours re-uploaded, and edits made on both
    /// sides are merged. Unverifiable versions stay in the inbox and never touch local data.
    func applyRemoteChanges(vaultID: UUID, keyVersion: Int, key: SymmetricKey, now: Date) throws {
        for change in try database.conflicts(vaultID: vaultID) {
            let itemID = change.server.itemID
            guard let remote = Self.verified(change.server, keyVersion: keyVersion, key: key) else { continue }
            guard let localRecord = change.local, let local = Self.verified(localRecord, keyVersion: keyVersion, key: key) else {
                try database.acceptRemoteVersion(itemID: itemID, now: now)
                continue
            }
            let hasUnsentEdit = try database.pendingChange(kind: .item, recordID: itemID) != nil
            if !hasUnsentEdit {
                if remote.revision > local.revision || remote == local {
                    try database.acceptRemoteVersion(itemID: itemID, now: now)
                    continue
                }
                if remote.revision < local.revision {
                    try database.rejectRemoteVersion(itemID: itemID, now: now)
                    continue
                }
            }
            let revision = max(local.revision, remote.revision) + 1
            let resolved: EncryptedItemRecord
            if var merged = ItemMerger.merge(local: local.item, remote: remote.item) {
                merged.revision = revision
                resolved = try ItemCodec.seal(merged, vaultID: vaultID, keyVersion: keyVersion, vaultKey: key)
            } else {
                resolved = try ItemCodec.sealTombstone(
                    itemID: itemID, vaultID: vaultID, keyVersion: keyVersion,
                    revision: revision, deletedAt: now.roundedToMilliseconds, vaultKey: key
                )
            }
            try database.resolveConflict(itemID: itemID, resolved: resolved, now: now)
        }
    }

    private static func verified(_ record: EncryptedItemRecord, keyVersion: Int, key: SymmetricKey) -> OpenedRecord? {
        guard record.keyVersion == keyVersion else { return nil }
        return try? ItemCodec.openAny(record, vaultKey: key)
    }

    static func checkStrength(_ password: String) throws {
        guard password.count >= minimumPasswordLength else {
            throw VaultSessionError.passwordTooShort(minimum: minimumPasswordLength)
        }
        guard PasswordStrength.bits(of: password) >= PasswordStrength.minimumMasterBits else {
            throw VaultSessionError.passwordTooWeak
        }
    }

    private static func searchableFields(_ item: VaultItem) -> [String] {
        var fields = [item.title] + item.tags + [item.folder ?? ""]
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
        case .secureNote, .vault, .unsupported:
            break
        }
        return fields
    }
}
