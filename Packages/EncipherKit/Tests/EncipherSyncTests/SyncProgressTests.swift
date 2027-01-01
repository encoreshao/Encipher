import CloudKit
import Foundation
import Testing
@testable import EncipherSync

@Suite struct SyncProgressTests {
    private struct StorageFailure: Error {}

    private func record(_ name: String, zone: String = "zone") -> CKRecord {
        CKRecord(recordType: "Item", recordID: CKRecord.ID(recordName: name, zoneID: CKRecordZone.ID(zoneName: zone)))
    }

    @Test func recordsThatCouldNotBeStoredAreRetriedInOrder() {
        var progress = SyncProgress()
        #expect(!progress.receive([record("a")]) { _ in throw StorageFailure() })
        #expect(progress.unapplied.count == 1)
        #expect(progress.settledStatus != .upToDate)

        var stored: [String] = []
        let changed = progress.receive([record("b")]) { records in
            stored = records.map(\.recordID.recordName)
            return true
        }
        #expect(changed)
        #expect(stored == ["a", "b"])
        #expect(progress.unapplied.isEmpty)
        #expect(progress.settledStatus == .upToDate)
    }

    @Test func uploadProblemStaysUntilThatRecordIsUploaded() {
        var progress = SyncProgress()
        progress.uploadFailed(record("a").recordID, message: "iCloud is full")
        progress.uploadSettled(record("b").recordID)
        #expect(progress.settledStatus == .failed("iCloud is full"))
        progress.uploadSettled(record("a").recordID)
        #expect(progress.settledStatus == .upToDate)
    }

    @Test func deletingAZoneClearsItsProblems() {
        var progress = SyncProgress()
        progress.uploadFailed(record("a", zone: "gone").recordID, message: "iCloud is full")
        progress.zoneDeleted(CKRecordZone.ID(zoneName: "gone"))
        #expect(progress.settledStatus == .upToDate)
    }
}
