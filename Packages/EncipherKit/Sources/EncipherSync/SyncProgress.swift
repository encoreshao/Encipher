import CloudKit

/// Sync problems that aren't fixed yet, so that something else succeeding can't hide them.
struct SyncProgress {
    /// Fetched records that couldn't be stored. The engine won't deliver them again, so they are
    /// kept for a retry, and its state isn't saved until they are stored.
    private(set) var unapplied: [CKRecord] = []
    private var fetchProblem: String?
    private var uploadProblems: [CKRecord.ID: String] = [:]

    var settledStatus: SyncCoordinator.Status {
        (fetchProblem ?? uploadProblems.values.first).map { .failed($0) } ?? .upToDate
    }

    /// Stores `records` after any left over from an earlier failure. Returns whether anything changed.
    mutating func receive(_ records: [CKRecord], apply: ([CKRecord]) throws -> Bool) -> Bool {
        unapplied += records
        guard !unapplied.isEmpty else { return false }
        do {
            let changed = try apply(unapplied)
            unapplied = []
            fetchProblem = nil
            return changed
        } catch {
            fetchProblem = error.localizedDescription
            return false
        }
    }

    mutating func uploadFailed(_ recordID: CKRecord.ID, message: String) {
        uploadProblems[recordID] = message
    }

    mutating func uploadSettled(_ recordID: CKRecord.ID) {
        uploadProblems[recordID] = nil
    }

    mutating func zoneDeleted(_ zoneID: CKRecordZone.ID) {
        uploadProblems = uploadProblems.filter { $0.key.zoneID != zoneID }
    }
}
