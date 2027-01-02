import EncipherBridge
import EncipherCrypto
import EncipherModels
import EncipherStorage
import EncipherSync
import EncipherUtilities
import EncipherVault
import LocalAuthentication
import Observation
import SwiftUI
#if os(iOS)
import BackgroundTasks
#endif

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case loading
        /// Fresh install with iCloud: looking for an existing vault before offering to create one.
        case checkingICloud
        case noVault
        case locked
        case unlocked
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    /// An item a link asked to open; the vault list consumes it once unlocked.
    var pendingItemID: UUID?
    /// Filtered by `searchText`; `allItems` is the unfiltered vault.
    private(set) var items: [VaultItem] = []
    private(set) var allItems: [VaultItem] = []
    /// The current vault's Recently Deleted, most recent first.
    private(set) var trashedItems: [VaultItem] = []
    /// Every vault this device can open, in the user's order.
    private(set) var vaults: [VaultSession.VaultSummary] = []
    /// The vault shown in the list; new items and imports go here.
    private(set) var currentVaultID: UUID? = UserDefaults.standard.string(forKey: AppModel.currentVaultKey).flatMap(UUID.init(uuidString:))
    private static let currentVaultKey = "currentVaultID"
    var currentVault: VaultSession.VaultSummary? {
        vaults.first { $0.id == currentVaultID } ?? vaults.first(where: \.isMain)
    }
    /// Folders created but not used yet. A folder exists in the vault only through its items,
    /// so these are kept until the vault locks.
    private(set) var emptyFolders: Set<String> = []
    private(set) var undecryptableCount = 0
    /// Sync changes that couldn't be verified with this device's key and were not applied.
    private(set) var unverifiedRemoteChangeCount = 0
    /// Edits made here before the vault key was rotated elsewhere, waiting for the previous master password.
    private(set) var unsentEditCount = 0
    private(set) var health = PasswordHealth()
    /// The last unlock used credentials from before the vault key was replaced elsewhere.
    private(set) var vaultKeyWasReplaced = false
    private(set) var biometricStatus: BiometricStatus = .unavailable
    private(set) var availableBiometry: BiometryKind = .none
    /// The system locked Face ID / Touch ID until the device password is entered.
    private(set) var isBiometryLocked = false
    /// nil when sync isn't available in this build.
    private(set) var syncStatus: SyncCoordinator.Status?
    /// The user chose not to sync with the iCloud account that replaced the vault's own.
    private(set) var keepsSyncOff = UserDefaults.standard.bool(forKey: AppModel.keepsSyncOffKey)
    private static let keepsSyncOffKey = "keepsSyncOffAfterAccountChange"
    /// The initial iCloud check didn't finish, so an existing vault might not have been found.
    private(set) var iCloudCheckFailed = false
    /// This device's vault was deleted from iCloud (by another device or in iCloud settings).
    var vaultRemovedFromICloud = false
    /// Additional vaults whose iCloud data disappeared although they weren't removed on another device.
    private(set) var vaultsMissingFromICloud: [VaultSession.VaultSummary] = []
    /// A different vault arrived from iCloud, e.g. after this device created its own offline.
    private(set) var otherVaultID: UUID?

    static let backgroundRefreshTaskID = "com.ekohe.encipher.refresh"
    var searchText = "" {
        didSet { Task { await refreshItems() } }
    }
    /// Shown once after the vault is created (or a new key is issued), before anything else.
    var pendingRecoveryKey: String?
    /// 0 means never. A preference, not a secret, so UserDefaults is fine.
    private(set) var autoLockSeconds = UserDefaults.standard.object(forKey: AppModel.autoLockDefaultsKey) as? Int ?? 300

    static let autoLockDefaultsKey = "autoLockSeconds"

    #if os(macOS)
    private(set) var quickAccessShortcut = UserDefaults.standard.string(forKey: QuickAccessShortcut.defaultsKey)
        .flatMap(QuickAccessShortcut.init(rawValue:)) ?? .default
    /// The chosen shortcut is already taken by another app.
    private(set) var quickAccessShortcutUnavailable = false
    @ObservationIgnored private var quickAccessPanel: QuickAccessPanel?
    #endif

    let websiteIcons = WebsiteIcons()
    let breachChecker = BreachChecker()
    let updates = UpdateChecker()
    var settingsSection: SettingsSection? = .general
    /// Shown briefly after a copy, so it's clear what is on the clipboard and that it will clear.
    private(set) var copyNotice: String?
    @ObservationIgnored private var copyNoticeTask: Task<Void, Never>?
    /// Item IDs, most recently opened or copied first. IDs only, so nothing about the items leaks.
    private(set) var recentItemIDs: [UUID] = (UserDefaults.standard.stringArray(forKey: AppModel.recentItemsKey) ?? [])
        .compactMap(UUID.init(uuidString:))
    private static let recentItemsKey = "recentItemIDs"

    @ObservationIgnored private var session: VaultSession?
    @ObservationIgnored private var sync: SyncCoordinator?
    @ObservationIgnored private var lockTriggers: LockTriggers?
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private let indexer = CredentialIdentityIndexer()

    func start() async {
        guard session == nil else { return }
        do {
            let database = try VaultEnvironment.makeDatabase()
            let session = VaultEnvironment.makeSession(database: database, autoLockInterval: Self.interval(autoLockSeconds))
            self.session = session
            websiteIcons.session = session
            breachChecker.session = session
            listen(to: session)
            await session.startAutoLockMonitor()
            lockTriggers = LockTriggers { [weak self] in
                Task { await self?.lock() }
            }
            Clipboard.clearOnQuit()
            #if os(macOS)
            let panel = QuickAccessPanel(model: self)
            quickAccessPanel = panel
            quickAccessShortcutUnavailable = !panel.register(quickAccessShortcut)
            #endif
            await refreshBiometricStatus()

            if VaultEnvironment.isCloudSyncAvailable {
                await startSync(database: database)
            }

            var state = try await session.state()
            if state == .noVault, let sync {
                phase = .checkingICloud
                iCloudCheckFailed = !(await Self.run(timeout: .seconds(15)) { try await sync.fetchChanges() })
                state = try await session.state()
            }
            phase = Self.phase(for: state)
            await refreshOtherVault()
        } catch {
            phase = .failed(UserMessage.for(error))
        }
    }

    // MARK: Vault lifecycle

    func createVault(password: String) async -> String? {
        await perform { session in
            let recoveryKey = try await session.createVault(password: password)
            self.pendingRecoveryKey = recoveryKey.displayString
            #if DEBUG
            if DemoVault.isRequested {
                for item in DemoVault.items { try await session.save(item, inVault: self.currentVault?.id) }
                await self.refreshItems()
            }
            #endif
            await self.uploadLocalChanges()
        }
    }

    func unlock(password: String, keepingThisDevicesKey: Bool = false) async -> String? {
        await perform { try await $0.unlock(password: password, keepingThisDevicesKey: keepingThisDevicesKey) }
    }

    func unlock(recoveryKey: String, keepingThisDevicesKey: Bool = false) async -> String? {
        await perform {
            try await $0.unlock(recoveryKey: RecoveryKey(displayString: recoveryKey), keepingThisDevicesKey: keepingThisDevicesKey)
        }
    }

    func unlockWithBiometrics(context: BiometricContext? = nil) async -> String? {
        guard let session else { return nil }
        do {
            try await session.unlockWithBiometrics(reason: String(localized: "Unlock your Encipher vault"), context: context)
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

    var biometryLockedMessage: String {
        #if os(macOS)
        String(localized: "\(availableBiometry.displayName) is locked by macOS. Unlock your Mac with its password to use it again.")
        #else
        String(localized: "\(availableBiometry.displayName) is locked. Unlock your device with its passcode to use it again.")
        #endif
    }

    var biometricOption: BiometricOption? {
        guard let kind = biometricStatus.availableKind, !isBiometryLocked else { return nil }
        return BiometricOption(kind: kind, autoPrompt: true) { [weak self] context in
            await self?.unlockWithBiometrics(context: context)
        }
    }

    func lock() async {
        await session?.lock()
    }

    // MARK: Security settings

    func setAutoLock(seconds: Int) {
        autoLockSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: Self.autoLockDefaultsKey)
        Task { await session?.setAutoLockInterval(Self.interval(seconds)) }
    }

    func changePassword(current: String, new: String) async -> String? {
        await perform { session in
            try await session.changePassword(current: current, new: new)
            await self.uploadLocalChanges()
        }
    }

    func regenerateRecoveryKey(password: String) async -> String? {
        await perform { session in
            let recoveryKey = try await session.regenerateRecoveryKey(password: password)
            self.pendingRecoveryKey = recoveryKey.displayString
            await self.uploadLocalChanges()
        }
    }

    func rotateVaultKey(password: String) async -> String? {
        await perform { session in
            let recoveryKey = try await session.rotateVaultKey(password: password)
            self.pendingRecoveryKey = recoveryKey.displayString
            await self.refreshItems()
            await self.refreshBiometricStatus()
            await self.uploadLocalChanges()
        }
    }

    private static func interval(_ seconds: Int) -> TimeInterval? {
        seconds > 0 ? TimeInterval(seconds) : nil
    }

    func recordActivity() {
        Task { await session?.recordActivity() }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            #if os(iOS)
            Task { await lock() }
            VaultDatabase.suspend()
            scheduleBackgroundRefresh()
            #endif
        case .active:
            #if os(iOS)
            VaultDatabase.resume()
            #endif
            Task { try? await sync?.fetchChanges() }
            Task { await refreshBiometricStatus() }
            Task { await updates.checkIfDue() }
        default:
            break
        }
    }

    // MARK: Items

    func save(_ item: VaultItem, inVault vaultID: UUID? = nil) async -> String? {
        await perform { session in
            try await session.save(item, inVault: vaultID ?? self.currentVault?.id)
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    func moveToTrash(id: UUID) async -> String? {
        await changeItems { _ = try await $0.moveToTrash(id: id) }
    }

    func restore(id: UUID) async -> String? {
        await changeItems { _ = try await $0.restore(id: id) }
    }

    func deletePermanently(id: UUID) async -> String? {
        await changeItems { try await $0.delete(id: id) }
    }

    func emptyTrash() async -> String? {
        guard let vaultID = currentVault?.id else { return nil }
        return await changeItems { try await $0.emptyTrash(inVault: vaultID) }
    }

    private func changeItems(_ change: (VaultSession) async throws -> Void) async -> String? {
        await perform { session in
            try await change(session)
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    // MARK: Generator history

    private static let generatorHistoryName = "generator-history"
    private static var generatorHistoryURL: URL? {
        try? VaultEnvironment.databaseURL().deletingLastPathComponent().appending(path: "GeneratorHistory.sealed")
    }

    @ObservationIgnored private var generatorHistoryCache: GeneratorHistory?
    @ObservationIgnored private var generatorHistoryWrite: Task<Void, Never>?

    /// Empty if there is none, or it can't be opened (e.g. sealed before a vault key rotation).
    func generatorHistory() async -> GeneratorHistory {
        if let generatorHistoryCache { return generatorHistoryCache }
        await generatorHistoryWrite?.value
        if let generatorHistoryCache { return generatorHistoryCache }
        guard let url = Self.generatorHistoryURL, let sealed = try? Data(contentsOf: url) else {
            generatorHistoryCache = GeneratorHistory()
            return GeneratorHistory()
        }
        guard let session,
              let data = try? await session.openLocalCache(sealed, name: Self.generatorHistoryName),
              let history = try? JSONDecoder().decode(GeneratorHistory.self, from: data)
        else { return GeneratorHistory() }
        if generatorHistoryCache == nil { generatorHistoryCache = history }
        return generatorHistoryCache ?? history
    }

    @discardableResult
    func recordGeneratedPassword(_ value: String) async -> GeneratorHistory {
        var history = await generatorHistory()
        history.record(value, at: .now)
        generatorHistoryCache = history
        let previous = generatorHistoryWrite
        let session = session
        generatorHistoryWrite = Task {
            await previous?.value
            guard let session, let url = Self.generatorHistoryURL, let data = try? JSONEncoder().encode(history),
                  let sealed = try? await session.sealLocalCache(data, name: Self.generatorHistoryName) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? sealed.write(to: url, options: .atomic)
        }
        return history
    }

    func clearGeneratorHistory() {
        generatorHistoryCache = GeneratorHistory()
        let previous = generatorHistoryWrite
        generatorHistoryWrite = Task {
            await previous?.value
            if let url = Self.generatorHistoryURL { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: Never-save sites

    private static let neverSaveName = "never-save"
    private static var neverSaveURL: URL? {
        try? VaultEnvironment.databaseURL().deletingLastPathComponent().appending(path: "NeverSave.sealed")
    }

    @ObservationIgnored private var neverSaveCache: Set<String>?
    @ObservationIgnored private var neverSaveWrite: Task<Void, Never>?

    /// Empty if there is none, or it can't be opened (e.g. sealed before a vault key rotation).
    func neverSaveDomains() async -> Set<String> {
        if let neverSaveCache { return neverSaveCache }
        await neverSaveWrite?.value
        if let neverSaveCache { return neverSaveCache }
        guard let url = Self.neverSaveURL, let sealed = try? Data(contentsOf: url) else {
            neverSaveCache = []
            return []
        }
        guard let session,
              let data = try? await session.openLocalCache(sealed, name: Self.neverSaveName),
              let domains = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        if neverSaveCache == nil { neverSaveCache = Set(domains) }
        return neverSaveCache ?? Set(domains)
    }

    /// Throws if the list wasn't written. Sealing fails while locked, so a read cut short by a lock never replaces the list.
    func addNeverSaveDomain(_ domain: String) async throws {
        guard let session, let url = Self.neverSaveURL else { throw VaultSessionError.locked }
        var domains = await neverSaveDomains()
        domains.insert(domain)
        neverSaveCache = domains
        let previous = neverSaveWrite
        let write = Task {
            await previous?.value
            let sealed = try await session.sealLocalCache(JSONEncoder().encode(domains.sorted()), name: Self.neverSaveName)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sealed.write(to: url, options: .atomic)
        }
        neverSaveWrite = Task { _ = try? await write.value }
        do {
            try await write.value
        } catch {
            neverSaveCache = nil
            throw error
        }
    }

    func clearNeverSaveDomains() {
        neverSaveCache = []
        let previous = neverSaveWrite
        neverSaveWrite = Task {
            await previous?.value
            if let url = Self.neverSaveURL { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: Copying and recents

    func copy(_ value: String, notice: String, from item: VaultItem.ID? = nil) {
        Clipboard.copySecret(value)
        if let item { markUsed(item) }
        copyNoticeTask?.cancel()
        copyNotice = notice
        copyNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.copyNotice = nil
        }
    }

    func markUsed(_ id: VaultItem.ID) {
        recentItemIDs.removeAll { $0 == id }
        recentItemIDs.insert(id, at: 0)
        recentItemIDs = Array(recentItemIDs.prefix(20))
        UserDefaults.standard.set(recentItemIDs.map(\.uuidString), forKey: Self.recentItemsKey)
    }

    /// Recently used first, then the most recently changed.
    func recentFirst(_ items: [VaultItem]) -> [VaultItem] {
        let rank = Dictionary(uniqueKeysWithValues: recentItemIDs.enumerated().map { ($1, $0) })
        return items.sorted { lhs, rhs in
            switch (rank[lhs.id], rank[rhs.id]) {
            case let (l?, r?): l < r
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): lhs.modifiedAt > rhs.modifiedAt
            }
        }
    }

    /// Logins in every vault, recently used first, each with the vault it's in.
    func browserLogins() async -> [BridgeVaultItem] {
        guard let session else { return [] }
        var entries: [UUID: BridgeVaultItem] = [:]
        for vault in vaults {
            for item in (try? await session.items(inVault: vault.id)) ?? [] {
                guard case .login = item.content else { continue }
                entries[item.id] = BridgeVaultItem(item: item, vaultID: vault.id, vaultName: vault.name, vaultColorIndex: vault.colorIndex)
            }
        }
        return recentFirst(entries.values.map(\.item)).compactMap { entries[$0.id] }
    }

    // MARK: Folders

    var folders: [String] {
        Set(allItems.compactMap(\.folder)).union(emptyFolders)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Returns false if the name is empty or already used.
    @discardableResult
    func createFolder(named name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !folders.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        emptyFolders.insert(name)
        return true
    }

    func moveItems(_ ids: Set<VaultItem.ID>, toFolder folder: String?) async -> String? {
        await updateItems { ids.contains($0.id) } change: { $0.folder = folder }
    }

    func renameFolder(_ folder: String, to newName: String) async -> String? {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != folder else { return nil }
        if emptyFolders.remove(folder) != nil { emptyFolders.insert(newName) }
        return await updateItems { $0.folder == folder } change: { $0.folder = newName }
    }

    /// Removes the folder; its items stay in the vault, outside any folder.
    func deleteFolder(_ folder: String) async -> String? {
        emptyFolders.remove(folder)
        return await updateItems { $0.folder == folder } change: { $0.folder = nil }
    }

    func setFavorite(_ isFavorite: Bool, for id: VaultItem.ID) async -> String? {
        await updateItems { $0.id == id } change: { $0.isFavorite = isFavorite }
    }

    private func updateItems(where matches: (VaultItem) -> Bool, change: (inout VaultItem) -> Void) async -> String? {
        let targets = allItems.filter(matches)
        guard !targets.isEmpty else { return nil }
        return await perform { session in
            for var item in targets {
                change(&item)
                try await session.save(item)
            }
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    /// Search for the quick-access window, independent of the main list's search field.
    func quickSearch(_ query: String) async -> [VaultItem] {
        guard let session else { return [] }
        await session.recordActivity()
        let matches = (try? await session.search(query)) ?? []
        return Array(matches.filter { if case .login = $0.content { true } else { false } }.prefix(30))
    }

    #if os(macOS)
    func setQuickAccessShortcut(_ shortcut: QuickAccessShortcut) {
        quickAccessShortcut = shortcut
        UserDefaults.standard.set(shortcut.rawValue, forKey: QuickAccessShortcut.defaultsKey)
        quickAccessShortcutUnavailable = !(quickAccessPanel?.register(shortcut) ?? true)
    }
    #endif

    func exportBackup(masterPassword: String, backupPassword: String, vaultID: UUID?) async throws -> Data {
        guard let session else { throw VaultSessionError.locked }
        return try await session.exportBackup(masterPassword: masterPassword, backupPassword: backupPassword, vaultID: vaultID)
    }

    func exportCSV(masterPassword: String, vaultID: UUID?) async throws -> Data {
        guard let session else { throw VaultSessionError.locked }
        return Data(PasswordExporter.csv(try await session.itemsForExport(masterPassword: masterPassword, vaultID: vaultID)).utf8)
    }

    func restoreBackup(_ data: Data, password: String) async throws -> ImportSummary {
        guard let session else { throw VaultSessionError.locked }
        let summary = try await session.restoreBackup(data, password: password, intoVault: currentVault?.id)
        await refreshItems()
        await reindex()
        await uploadLocalChanges()
        return summary
    }

    func importItems(_ items: [VaultItem]) async throws -> ImportSummary {
        guard let session else { throw VaultSessionError.locked }
        let summary = try await session.importItems(items, intoVault: currentVault?.id)
        await refreshItems()
        await reindex()
        await uploadLocalChanges()
        return summary
    }

    // MARK: Sync

    var syncDescription: String {
        switch syncStatus {
        case nil: String(localized: "Off. iCloud sync needs a signed build.")
        case .starting?: String(localized: "Starting…")
        case .syncing?: String(localized: "Syncing…")
        case .upToDate?: String(localized: "Up to date")
        case .noAccount?: String(localized: "Sign in to iCloud to sync this vault.")
        case .accountChanged?: String(localized: "Off. A different iCloud account is signed in.")
        case .failed(let message)?: String(localized: "Problem: \(message)")
        }
    }

    private func startSync(database: VaultDatabase) async {
        let sync = SyncCoordinator(
            containerIdentifier: VaultEnvironment.cloudKitContainerIdentifier,
            database: database,
            onRemoteChange: { [weak self] in await self?.remoteChangesArrived() },
            onStatus: { [weak self] status in await self?.setSyncStatus(status) },
            onVaultRemoved: { [weak self] vaultID in await self?.vaultRemoved(vaultID) }
        )
        self.sync = sync
        await sync.start()
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #else
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// Uploads this vault to the iCloud account that is signed in now.
    func syncWithCurrentAccount() async {
        setKeepsSyncOff(false)
        await sync?.useCurrentAccount()
    }

    func setKeepsSyncOff(_ keepsOff: Bool) {
        keepsSyncOff = keepsOff
        UserDefaults.standard.set(keepsOff, forKey: Self.keepsSyncOffKey)
    }

    private func setSyncStatus(_ status: SyncCoordinator.Status) {
        syncStatus = status
    }

    private func vaultRemoved(_ vaultID: UUID) async {
        if await session?.vaultID() == vaultID {
            vaultRemovedFromICloud = true
        } else {
            try? await session?.zoneRemoved(vaultID: vaultID)
            await refreshItems()
        }
    }

    // MARK: Vaults

    func switchVault(to id: UUID) async {
        guard id != currentVault?.id else { return }
        currentVaultID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.currentVaultKey)
        emptyFolders = []
        searchText = ""
        await refreshItems()
    }

    /// Switches to the vault holding the live item; false when no vault has it.
    func showVault(containing itemID: UUID) async -> Bool {
        guard let session else { return false }
        for vault in vaults where (try? await session.items(inVault: vault.id))?.contains(where: { $0.id == itemID }) == true {
            await switchVault(to: vault.id)
            return true
        }
        return false
    }

    /// Creates a vault and switches to it.
    func addVault(named name: String, colorIndex: Int, website: String?, logoURL: String?) async -> String? {
        var created: UUID?
        let message = await perform { session in
            created = try await session.addVault(named: name, colorIndex: colorIndex, website: website, logoURL: logoURL)
            await self.uploadLocalChanges()
        }
        if let created { await switchVault(to: created) }
        return message
    }

    func updateVault(_ id: UUID, name: String, colorIndex: Int, website: String?, logoURL: String?) async -> String? {
        await perform { session in
            try await session.updateVault(id, name: name, colorIndex: colorIndex, website: website, logoURL: logoURL)
            await self.refreshItems()
            await self.uploadLocalChanges()
        }
    }

    func moveVault(_ id: UUID, by offset: Int) async {
        guard let index = vaults.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), vaults.count - 1)
        guard target != index else { return }
        vaults.insert(vaults.remove(at: index), at: target)
        let order = vaults.map(\.id)
        _ = await perform { try await $0.setVaultOrder(order) }
        await refreshItems()
        await uploadLocalChanges()
    }

    /// Deletes an additional vault and its items here, in iCloud, and on the other devices.
    func removeVault(_ id: UUID) async -> String? {
        await perform { session in
            try await session.removeVault(id)
            await self.sync?.deleteFromICloud(vaultID: id)
            if self.currentVaultID == id {
                self.currentVaultID = nil
                UserDefaults.standard.removeObject(forKey: Self.currentVaultKey)
            }
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    func moveItem(_ id: VaultItem.ID, toVault vaultID: UUID) async -> String? {
        await perform { session in
            try await session.moveItem(id: id, toVault: vaultID)
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    func keepVaultAndUploadAgain() async {
        vaultRemovedFromICloud = false
        guard let vaultID = await session?.vaultID() else { return }
        await sync?.reupload(vaultID: vaultID)
    }

    func uploadAgain(vaultID: UUID) async {
        await sync?.reupload(vaultID: vaultID)
        await refreshItems()
    }

    func deleteVaultFromThisDevice() async {
        clearGeneratorHistory()
        clearNeverSaveDomains()
        vaultRemovedFromICloud = false
        do {
            try await session?.deleteLocalVault()
            items = []
            allItems = []
            websiteIcons.deleteCache()
            breachChecker.deleteCache()
            recentItemIDs = []
            UserDefaults.standard.removeObject(forKey: Self.recentItemsKey)
            phase = .noVault
        } catch {
            phase = .failed(UserMessage.for(error))
        }
    }

    func combineIntoOtherVault(password: String) async -> String? {
        guard let otherVaultID else { return nil }
        return await perform { session in
            let result = try await session.combine(into: otherVaultID, password: password)
            await self.sync?.deleteFromICloud(vaultID: result.removedVaultID)
            self.otherVaultID = nil
            await self.refreshItems()
            await self.reindex()
            await self.refreshBiometricStatus()
            await self.uploadLocalChanges()
        }
    }

    func recoverUnsentEdits(previousPassword: String) async -> String? {
        await perform { session in
            try await session.recoverUnsentEdits(previousPassword: previousPassword)
            await self.refreshItems()
            await self.reindex()
            await self.uploadLocalChanges()
        }
    }

    func discardUnsentEdits() async {
        try? await session?.discardUnsentEdits()
        await refreshItems()
    }

    private func refreshOtherVault() async {
        otherVaultID = (try? await session?.otherVaultIDs())?.first
    }

    /// Push notification or scheduled refresh while in the background: briefly resume the
    /// database (it's suspended in the background on iOS), sync, and suspend it again.
    func backgroundRefresh() async {
        guard let sync else { return }
        #if os(iOS)
        VaultDatabase.resume()
        #endif
        _ = await Self.run(timeout: .seconds(25)) {
            try await sync.fetchChanges()
            try await sync.sendChanges()
        }
        #if os(iOS)
        if UIApplication.shared.applicationState != .active {
            VaultDatabase.suspend()
        }
        #endif
    }

    func scheduleBackgroundRefresh() {
        #if os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshTaskID)
        request.earliestBeginDate = .now.addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }

    private func uploadLocalChanges() async {
        await sync?.queueLocalChanges()
    }

    /// Another device changed the vault. If unlocked, reload (which also merges any parked
    /// conflicts); if a vault appeared on a fresh install, move to the lock screen.
    private func remoteChangesArrived() async {
        guard let session else { return }
        switch try? await session.state() {
        case .unlocked?:
            try? await session.reload()
            await refreshItems()
            await reindex()
            await uploadLocalChanges()
        case .locked?:
            if phase == .noVault || phase == .checkingICloud {
                phase = .locked
            }
        default:
            break
        }
        await refreshBiometricStatus()
        await refreshOtherVault()
    }

    /// Whether `operation` finished (without throwing) before the timeout.
    private static func run(timeout: Duration, _ operation: @escaping @Sendable () async throws -> Void) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await operation()) != nil }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let finished = await group.next() ?? false
            group.cancelAll()
            return finished
        }
    }

    // MARK: Private

    private func perform(_ body: (VaultSession) async throws -> Void) async -> String? {
        guard let session else { return String(localized: "The vault isn't open yet.") }
        do {
            try await body(session)
            vaultKeyWasReplaced = false
            return nil
        } catch {
            vaultKeyWasReplaced = error as? VaultSessionError == .vaultKeyReplaced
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
                    // Unlocking merges conflicts parked by sync; upload the results.
                    await self.uploadLocalChanges()
                } else {
                    self.items = []
                    self.allItems = []
                    self.trashedItems = []
                    self.generatorHistoryCache = nil
                    self.neverSaveCache = nil
                    self.emptyFolders = []
                    self.websiteIcons.clearMemory()
                    self.undecryptableCount = 0
                    self.unsentEditCount = 0
                    self.healthTask?.cancel()
                    self.health = PasswordHealth()
                    self.breachChecker.clearMemory()
                    self.vaultsMissingFromICloud = []
                    Clipboard.clearIfOurs()
                }
            }
        }
    }

    func refreshBiometricStatus() async {
        var error: NSError?
        isBiometryLocked = !LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            && error?.code == LAError.Code.biometryLockout.rawValue
        availableBiometry = session?.availableBiometry() ?? .none
        biometricStatus = (try? await session?.biometricStatus()) ?? .unavailable
    }

    private func refreshItems() async {
        guard let session else { return }
        vaults = (try? await session.vaults()) ?? []
        vaultsMissingFromICloud = (try? await session.vaultsMissingFromICloud()) ?? []
        if let currentVaultID, !vaults.contains(where: { $0.id == currentVaultID }) {
            self.currentVaultID = nil
        }
        guard let vault = currentVault else {
            allItems = []
            trashedItems = []
            items = []
            return
        }
        allItems = (try? await session.items(inVault: vault.id)) ?? []
        trashedItems = (try? await session.trashedItems(inVault: vault.id)) ?? []
        if searchText.isEmpty {
            items = allItems
        } else {
            let inVault = Set(allItems.map(\.id))
            items = ((try? await session.search(searchText)) ?? []).filter { inVault.contains($0.id) }
        }
        undecryptableCount = (try? await session.undecryptableItemIDs().count) ?? 0
        unverifiedRemoteChangeCount = (try? await session.unverifiedRemoteChangeCount()) ?? 0
        unsentEditCount = (try? await session.unsentEditCount()) ?? 0
    }

    private func reindex() async {
        guard let all = try? await session?.items() else { return }
        // The system can take minutes to answer; waiting here would keep items on screen after a lock.
        indexTask?.cancel()
        indexTask = Task { [indexer] in await indexer.update(with: all) }
        refreshHealth(all)
    }

    private func refreshHealth(_ items: [VaultItem]) {
        healthTask?.cancel()
        let task = Task(priority: .utility) {
            await updateHealth(items)
            let before = breachChecker.results
            await breachChecker.check(Set(items.compactMap(PasswordHealth.password(of:))))
            if breachChecker.results != before { await updateHealth(items) }
        }
        healthTask = task
    }

    private func updateHealth(_ items: [VaultItem]) async {
        let breaches = breachChecker.results
        let result = await Task.detached(priority: .utility) { PasswordHealth(items: items, breaches: breaches) }.value
        // A newer refresh or a lock may have happened meanwhile.
        if !Task.isCancelled { health = result }
    }

    func setChecksBreaches(_ enabled: Bool) async {
        breachChecker.setEnabled(enabled)
        if let all = try? await session?.items() { refreshHealth(all) }
    }

    func ignoreWarning(_ finding: PasswordHealth.Finding, for id: VaultItem.ID) async -> String? {
        await updateItems { $0.id == id } change: { $0.ignoredWarnings.append(finding.rawValue) }
    }

    private static func phase(for state: VaultSession.State) -> Phase {
        switch state {
        case .noVault: .noVault
        case .locked: .locked
        case .unlocked: .unlocked
        }
    }
}
