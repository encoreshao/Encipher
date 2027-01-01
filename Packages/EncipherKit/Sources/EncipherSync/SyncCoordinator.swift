import CloudKit
import EncipherStorage
import Foundation
import os

/// Runs `CKSyncEngine` against the user's private CloudKit database. Only the main app runs
/// this; the AutoFill extension writes to the local pending-change queue, which is drained here.
public actor SyncCoordinator: CKSyncEngineDelegate {
    public enum Status: Equatable, Sendable {
        case starting
        case syncing
        case upToDate
        case noAccount
        /// A different iCloud account signed in; sync is off until the user decides.
        case accountChanged
        case failed(String)
    }

    private static let logger = Logger(subsystem: "com.ekohe.encipher", category: "sync")

    private let containerIdentifier: String
    private let database: VaultDatabase
    private let handler: SyncChangeHandler
    private let onRemoteChange: @Sendable () async -> Void
    private let onStatus: @Sendable (Status) async -> Void
    private let onVaultRemoved: @Sendable (UUID) async -> Void
    private var engine: CKSyncEngine?
    /// Pending local changes each in-flight upload will satisfy, keyed by record.
    private var inFlight: [CKRecord.ID: PendingChange] = [:]
    private var progress = SyncProgress()
    private var isSignedOut = false

    public init(
        containerIdentifier: String,
        database: VaultDatabase,
        onRemoteChange: @escaping @Sendable () async -> Void,
        onStatus: @escaping @Sendable (Status) async -> Void,
        onVaultRemoved: @escaping @Sendable (UUID) async -> Void
    ) {
        self.containerIdentifier = containerIdentifier
        self.database = database
        handler = SyncChangeHandler(database: database)
        self.onRemoteChange = onRemoteChange
        self.onStatus = onStatus
        self.onVaultRemoved = onVaultRemoved
    }

    public func start() async {
        guard engine == nil else { return }
        await onStatus(.starting)
        let container = CKContainer(identifier: containerIdentifier)
        guard await mayStart(in: container) else {
            await onStatus(.accountChanged)
            return
        }
        guard engine == nil else { return }
        let state = (try? database.loadSyncState()).flatMap {
            try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
        }
        engine = CKSyncEngine(CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: state,
            delegate: self
        ))
        queueLocalChanges()
    }

    /// Sync this vault with the iCloud account that is signed in now.
    public func useCurrentAccount() async {
        guard let account = try? database.pausedSyncAccount() else { return }
        try? database.setSyncAccount(account)
        await start()
    }

    /// Hands everything in the local pending-change queue to the engine; it uploads soon after.
    public func queueLocalChanges() {
        guard let engine, let uploads = try? handler.pendingUploads() else { return }
        engine.state.add(pendingDatabaseChanges: uploads.zones.map { .saveZone(CKRecordZone(zoneID: $0)) })
        engine.state.add(pendingRecordZoneChanges: uploads.records.map { .saveRecord($0) })
    }

    public func fetchChanges() async throws {
        try await engine?.fetchChanges()
    }

    public func sendChanges() async throws {
        try await engine?.sendChanges()
    }

    /// Keep a vault whose iCloud zone was removed: upload it again from this device.
    public func reupload(vaultID: UUID) {
        try? database.prepareReupload(vaultID: vaultID)
        queueLocalChanges()
    }

    /// Delete a vault's zone (and every record in it) from iCloud.
    public func deleteFromICloud(vaultID: UUID) {
        progress.zoneDeleted(SyncRecordMapper.zoneID(vaultID: vaultID))
        engine?.state.add(pendingDatabaseChanges: [.deleteZone(SyncRecordMapper.zoneID(vaultID: vaultID))])
    }

    // MARK: CKSyncEngineDelegate

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        // An engine dropped after an account change must not touch the vault any more.
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let update):
            // Until everything fetched is stored, a relaunch must fetch it again.
            if progress.unapplied.isEmpty {
                try? database.saveSyncState(JSONEncoder().encode(update.stateSerialization))
            }

        case .accountChange(let change):
            await handleAccountChange(change, engine: syncEngine)

        case .fetchedRecordZoneChanges(let changes):
            await receive(changes.modifications.map(\.record))

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions {
                guard let vaultID = SyncRecordMapper.vaultID(zoneID: deletion.zoneID) else { continue }
                if deletion.reason == .encryptedDataReset {
                    // iCloud reset its encryption keys; our data is still valid, so put it back.
                    reupload(vaultID: vaultID)
                } else {
                    await onVaultRemoved(vaultID)
                }
            }

        case .sentRecordZoneChanges(let sent):
            await handleSent(sent, engine: syncEngine)

        case .willFetchChanges, .willSendChanges:
            if !isSignedOut { await onStatus(.syncing) }

        case .didFetchChanges, .didSendChanges:
            await receive([])
            if !isSignedOut { await onStatus(progress.settledStatus) }

        default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        var records: [CKRecord.ID: CKRecord] = [:]
        for change in changes {
            guard case .saveRecord(let recordID) = change else { continue }
            if let record = try? handler.recordToSend(recordID) {
                records[recordID] = record
                inFlight[recordID] = try? handler.pendingChange(for: recordID)
            }
        }
        let prepared = records
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { prepared[$0] }
    }

    // MARK: Private

    private func receive(_ records: [CKRecord]) async {
        let changed = progress.receive(records, apply: handler.applyFetched)
        if !progress.unapplied.isEmpty {
            Self.logger.error("Storing \(self.progress.unapplied.count, privacy: .public) fetched changes failed; they will be retried")
        }
        if changed { await onRemoteChange() }
    }

    private func handleAccountChange(_ change: CKSyncEngine.Event.AccountChange, engine: CKSyncEngine) async {
        switch change.changeType {
        case .signIn(let currentUser):
            await signedIn(currentUser)
        case .signOut(let previousUser):
            try? database.accountSignedOut(previousUser.recordName)
            forgetServerState()
            isSignedOut = true
            await onStatus(.noAccount)
        case .switchAccounts(let previousUser, let currentUser):
            try? database.accountSignedOut(previousUser.recordName)
            forgetServerState()
            await signedIn(currentUser)
        @unknown default:
            break
        }
    }

    private func signedIn(_ user: CKRecord.ID) async {
        isSignedOut = false
        guard (try? database.accountSignedIn(user.recordName)) == true else {
            engine = nil
            forgetServerState()
            await onStatus(.accountChanged)
            return
        }
        try? database.enqueueAllRecords()
        queueLocalChanges()
    }

    /// Keep the local vault; its server metadata belongs to the previous account.
    private func forgetServerState() {
        try? database.resetSyncMetadata()
        inFlight.removeAll()
        progress = SyncProgress()
    }

    /// False while another account's vault is on this device. Signing back in to the original account resumes sync.
    private func mayStart(in container: CKContainer) async -> Bool {
        guard let paused = try? database.pausedSyncAccount() else { return true }
        let current = try? await container.userRecordID().recordName
        let hasVault = (try? database.headers().isEmpty) != true
        guard let account = hasVault ? try? database.syncAccount() : paused,
              !hasVault || current == account
        else { return false }
        try? database.setSyncAccount(account)
        return true
    }

    private func handleSent(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) async {
        for record in sent.savedRecords {
            try? handler.didSave(record, satisfying: inFlight.removeValue(forKey: record.recordID))
            progress.uploadSettled(record.recordID)
        }

        var retryRecords: [CKSyncEngine.PendingRecordZoneChange] = []
        var newZones: [CKSyncEngine.PendingDatabaseChange] = []
        var remoteChanged = false

        for failure in sent.failedRecordSaves {
            let recordID = failure.record.recordID
            inFlight[recordID] = nil
            switch failure.error.code {
            case .serverRecordChanged:
                guard let serverRecord = failure.error.serverRecord,
                      let outcome = try? handler.serverRecordChanged(serverRecord)
                else { continue }
                switch outcome {
                case .settled, .awaitingMerge:
                    remoteChanged = true
                    progress.uploadSettled(recordID)
                case .resend: retryRecords.append(.saveRecord(recordID))
                }
            case .zoneNotFound:
                newZones.append(.saveZone(CKRecordZone(zoneID: recordID.zoneID)))
                retryRecords.append(.saveRecord(recordID))
            case .unknownItem:
                try? handler.forgetServerRecord(recordID)
                retryRecords.append(.saveRecord(recordID))
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                 .notAuthenticated, .operationCancelled, .requestRateLimited:
                break // The engine retries these itself.
            default:
                Self.logger.error("Upload failed: CKError \(failure.error.code.rawValue, privacy: .public): \(failure.error.localizedDescription, privacy: .private)")
                progress.uploadFailed(recordID, message: failure.error.localizedDescription)
                await onStatus(progress.settledStatus)
            }
        }

        if !newZones.isEmpty { engine.state.add(pendingDatabaseChanges: newZones) }
        if !retryRecords.isEmpty { engine.state.add(pendingRecordZoneChanges: retryRecords) }
        if remoteChanged { await onRemoteChange() }
    }
}
