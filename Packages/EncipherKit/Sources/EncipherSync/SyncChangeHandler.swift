import CloudKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation

/// The storage side of sync, kept separate from `CKSyncEngine` so it can be tested without iCloud.
public struct SyncChangeHandler: Sendable {
    public enum ConflictOutcome: Equatable, Sendable {
        /// Nothing left to send for this record.
        case settled
        /// Parked until the vault is unlocked and the two versions can be verified and merged.
        case awaitingMerge
        /// The server holds an older version; send ours again on top of its change tag.
        case resend
    }

    let database: VaultDatabase

    public init(database: VaultDatabase) {
        self.database = database
    }

    // MARK: Fetch

    /// Takes in records fetched from the server. Items are never applied directly: they wait
    /// in the inbox until the vault is unlocked and they can be decrypted, authenticated and
    /// checked against the local revision. Returns whether anything was received.
    @discardableResult
    public func applyFetched(_ records: [CKRecord]) throws -> Bool {
        var changed = false
        for record in records {
            if try isEcho(record) { continue }
            if let header = SyncRecordMapper.header(from: record) {
                if try applyServerHeader(header, record: record) != .resend { changed = true }
            } else if let item = SyncRecordMapper.item(from: record) {
                try database.saveConflict(serverVersion: item)
                changed = true
            }
        }
        return changed
    }

    // MARK: Send

    /// The record to upload for a pending change, or nil if there is nothing to send right now
    /// (the record is gone, or it is waiting for a conflict merge).
    public func recordToSend(_ recordID: CKRecord.ID) throws -> CKRecord? {
        switch SyncRecordMapper.identify(recordID) {
        case .header(let vaultID)?:
            guard let header = try database.header(vaultID: vaultID) else { return nil }
            return try SyncRecordMapper.record(for: header, systemFields: database.headerSystemFields(vaultID: vaultID))
        case .item(_, let itemID)?:
            guard !(try database.hasConflict(itemID: itemID)),
                  let item = try database.item(itemID: itemID)
            else { return nil }
            // Sealed before a key rotation made elsewhere; the next unlock re-seals it under the new key.
            if let header = try database.header(vaultID: item.vaultID), item.keyVersion < header.keyVersion { return nil }
            return SyncRecordMapper.record(for: item)
        case nil:
            return nil
        }
    }

    /// The local pending change a record upload will satisfy; recorded before sending so an
    /// edit made while the upload is in flight stays queued.
    public func pendingChange(for recordID: CKRecord.ID) throws -> PendingChange? {
        switch SyncRecordMapper.identify(recordID) {
        case .header(let vaultID)?: try database.pendingChange(kind: .header, recordID: vaultID)
        case .item(_, let itemID)?:
            try database.pendingChange(kind: .item, recordID: itemID) ?? database.pendingChange(kind: .reseal, recordID: itemID)
        case nil: nil
        }
    }

    public func didSave(_ record: CKRecord, satisfying pending: PendingChange?) throws {
        let systemFields = SyncRecordMapper.systemFields(of: record)
        switch SyncRecordMapper.identify(record.recordID) {
        case .header(let vaultID)?:
            try database.updateHeaderSystemFields(vaultID: vaultID, ckSystemFields: systemFields)
        case .item(_, let itemID)?:
            try database.updateItemSystemFields(itemID: itemID, ckSystemFields: systemFields)
        case nil:
            return
        }
        if let pending {
            try database.removePendingChanges([pending])
        }
    }

    /// The server rejected an upload because another device changed the record first.
    public func serverRecordChanged(_ serverRecord: CKRecord) throws -> ConflictOutcome {
        if let header = SyncRecordMapper.header(from: serverRecord) {
            return try applyServerHeader(header, record: serverRecord)
        }
        guard let server = SyncRecordMapper.item(from: serverRecord) else { return .settled }
        if let local = try database.item(itemID: server.itemID),
           local.payload == server.payload, local.isDeleted == server.isDeleted {
            try database.updateItemSystemFields(itemID: server.itemID, ckSystemFields: SyncRecordMapper.systemFields(of: serverRecord))
            try database.discardPendingChanges(kind: .item, recordID: server.itemID)
            try database.discardPendingChanges(kind: .reseal, recordID: server.itemID)
            return .settled
        }
        try database.saveConflict(serverVersion: server)
        return .awaitingMerge
    }

    /// The server no longer has the record (e.g. its zone was recreated): upload it fresh.
    public func forgetServerRecord(_ recordID: CKRecord.ID) throws {
        switch SyncRecordMapper.identify(recordID) {
        case .header(let vaultID)?:
            try database.updateHeaderSystemFields(vaultID: vaultID, ckSystemFields: nil)
        case .item(_, let itemID)?:
            try database.updateItemSystemFields(itemID: itemID, ckSystemFields: nil)
        case nil:
            break
        }
    }

    /// Records and new zones to hand to the sync engine for everything queued locally.
    public func pendingUploads() throws -> (zones: [CKRecordZone.ID], records: [CKRecord.ID]) {
        var zones: [CKRecordZone.ID] = []
        var records: [CKRecord.ID] = []
        for change in try database.pendingChanges() {
            switch change.kind {
            case .header:
                zones.append(SyncRecordMapper.zoneID(vaultID: change.vaultID))
                records.append(SyncRecordMapper.recordID(.header(vaultID: change.vaultID)))
            case .item, .reseal:
                records.append(SyncRecordMapper.recordID(.item(vaultID: change.vaultID, itemID: change.recordID)))
            }
        }
        return (Array(Set(zones)), records)
    }

    /// A fetched record this device already has (typically its own upload coming back).
    /// Applying it could overwrite a newer local edit that hasn't been sent yet.
    private func isEcho(_ record: CKRecord) throws -> Bool {
        guard let serverTag = record.recordChangeTag else { return false }
        let localFields: Data?
        switch SyncRecordMapper.identify(record.recordID) {
        case .header(let vaultID)?: localFields = try database.headerSystemFields(vaultID: vaultID)
        case .item(_, let itemID)?: localFields = try database.item(itemID: itemID)?.ckSystemFields
        case nil: return false
        }
        return SyncRecordMapper.changeTag(of: localFields) == serverTag
    }

    /// Headers never go backwards: an older one (stale, or replayed by the server) is refused
    /// and ours is sent again. A newer one, or a concurrent change at the same revision, is
    /// taken; the session verifies it with the vault key at the next unlock and falls back to
    /// the previous header if it doesn't check out.
    private func applyServerHeader(_ remote: VaultHeader, record: CKRecord) throws -> ConflictOutcome {
        let systemFields = SyncRecordMapper.systemFields(of: record)
        if let local = try database.header(vaultID: remote.vaultID) {
            if local.isNewer(than: remote) {
                try database.updateHeaderSystemFields(vaultID: remote.vaultID, ckSystemFields: systemFields)
                if try database.pendingChange(kind: .header, recordID: remote.vaultID) == nil {
                    try database.saveHeader(local)
                }
                return .resend
            }
            if local == remote {
                try database.updateHeaderSystemFields(vaultID: remote.vaultID, ckSystemFields: systemFields)
                try database.discardPendingChanges(kind: .header, recordID: remote.vaultID)
                return .settled
            }
        }
        try database.discardPendingChanges(kind: .header, recordID: remote.vaultID)
        try database.applyRemoteHeader(remote, ckSystemFields: systemFields)
        return .settled
    }
}
