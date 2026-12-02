import CryptoKit
import EncipherCrypto
import EncipherModels
import EncipherStorage
import Foundation
import Testing
@testable import EncipherVault

/// Stands in for the Secure Enclave: a software key, with switches for the failure modes.
final class FakeWrapper: VaultKeyWrapper, @unchecked Sendable {
    var kind: BiometryKind = .faceID
    var deviceKey: SymmetricKey?
    var unwrapError: BiometricError?
    var lastReason: String?

    func biometryKind() -> BiometryKind { kind }

    func createKey() throws { deviceKey = SymmetricKey(size: .bits256) }

    func wrap(_ key: SymmetricKey) throws -> Data {
        guard let deviceKey else { throw BiometricError.keyInvalidated }
        return try AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: deviceKey).combined!
    }

    func unwrap(_ wrapped: Data, reason: String, context: BiometricContext?) throws -> SymmetricKey {
        lastReason = reason
        if let unwrapError { throw unwrapError }
        guard let deviceKey else { throw BiometricError.keyInvalidated }
        return SymmetricKey(data: try AES.GCM.open(AES.GCM.SealedBox(combined: wrapped), using: deviceKey))
    }

    func deleteKey() throws { deviceKey = nil }
}

final class MemoryStore: BiometricEnrollmentStore, @unchecked Sendable {
    var enrollment: BiometricEnrollment?
    func load() throws -> BiometricEnrollment? { enrollment }
    func save(_ enrollment: BiometricEnrollment) throws { self.enrollment = enrollment }
    func delete() throws { enrollment = nil }
}

final class BootClock: @unchecked Sendable {
    var bootTime: Date? = Date(timeIntervalSince1970: 1_700_000_000)
}

private let fastPolicy = KDFPolicy(opsRange: 1...10, memRange: (8 * 1024 * 1024)...(128 * 1024 * 1024))
private let password = "correct horse battery"
private let day: TimeInterval = 86_400

@Suite struct BiometricUnlockTests {
    let db: VaultDatabase
    let wrapper = FakeWrapper()
    let store = MemoryStore()
    let clock = BootClock()
    let session: VaultSession
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        db = try VaultDatabase.inMemory()
        session = Self.makeSession(db, wrapper: wrapper, store: store, clock: clock)
    }

    private static func makeSession(_ db: VaultDatabase, wrapper: FakeWrapper?, store: MemoryStore, clock: BootClock) -> VaultSession {
        let biometrics = wrapper.map { wrapper in
            BiometricConfiguration(wrapper: wrapper, store: store, bootTime: { clock.bootTime })
        }
        return VaultSession(database: db, kdfPolicy: fastPolicy, biometrics: biometrics) {
            KDFParams(salt: withUnsafeBytes(of: UUID().uuid) { Data($0) }, opsLimit: 1, memLimitBytes: 8 * 1024 * 1024)
        }
    }

    private func enrolledAndLocked(at time: Date) async throws {
        _ = try await session.createVault(password: password, now: time)
        try await session.save(VaultItem(title: "Bank", content: .secureNote), now: time)
        try await session.enableBiometrics()
        await session.lock()
    }

    @Test func unavailableWithoutHardwareOrConfiguration() async throws {
        wrapper.kind = .none
        #expect(try await session.biometricStatus() == .unavailable)
        let plain = Self.makeSession(db, wrapper: nil, store: store, clock: clock)
        #expect(try await plain.biometricStatus() == .unavailable)
    }

    @Test func disabledUntilEnabledAndEnablingNeedsUnlockedVault() async throws {
        _ = try await session.createVault(password: password)
        #expect(try await session.biometricStatus() == .disabled)
        await session.lock()
        await #expect(throws: VaultSessionError.locked) { try await session.enableBiometrics() }
    }

    @Test func unlocksWithFaceIDAfterEnabling() async throws {
        try await enrolledAndLocked(at: t0)
        #expect(try await session.biometricStatus(now: t0) == .available(.faceID))

        try await session.unlockWithBiometrics(reason: "Unlock your vault", now: t0.addingTimeInterval(60))
        #expect(try await session.state() == .unlocked)
        #expect(try await session.items().map(\.title) == ["Bank"])
        #expect(wrapper.lastReason == "Unlock your vault")
    }

    @Test func storedEnrollmentNeverContainsThePlainVaultKey() async throws {
        _ = try await session.createVault(password: password, now: t0)
        try await session.enableBiometrics()
        let key = try #require(await session.unlocked?.vaultKey).withUnsafeBytes { Data($0) }
        let wrapped = try #require(store.enrollment?.wrappedVaultKey)
        #expect(wrapped.range(of: key) == nil)
    }

    @Test func requiresPasswordAfterFourteenDays() async throws {
        try await enrolledAndLocked(at: t0)
        let later = t0.addingTimeInterval(15 * day)
        #expect(try await session.biometricStatus(now: later) == .passwordRequired(.expired))
        await #expect(throws: VaultSessionError.passwordRequired(.expired)) {
            try await session.unlockWithBiometrics(reason: "r", now: later)
        }

        try await session.unlock(password: password, now: later)
        #expect(try await session.biometricStatus(now: later) == .available(.faceID))
    }

    @Test func biometricUnlocksAndReEnablingDoNotExtendTheDeadline() async throws {
        try await enrolledAndLocked(at: t0)
        try await session.unlockWithBiometrics(reason: "r", now: t0.addingTimeInterval(10 * day))
        try await session.disableBiometrics()
        try await session.enableBiometrics()
        await session.lock()
        #expect(try await session.biometricStatus(now: t0.addingTimeInterval(15 * day)) == .passwordRequired(.expired))
    }

    @Test func requiresPasswordAfterRestart() async throws {
        try await enrolledAndLocked(at: t0)
        clock.bootTime = clock.bootTime?.addingTimeInterval(3_600)
        #expect(try await session.biometricStatus(now: t0) == .passwordRequired(.restarted))

        try await session.unlock(password: password, now: t0)
        #expect(try await session.biometricStatus(now: t0) == .available(.faceID))
    }

    @Test func invalidatedKeyTurnsBiometricsOff() async throws {
        try await enrolledAndLocked(at: t0)
        wrapper.unwrapError = .keyInvalidated
        await #expect(throws: BiometricError.keyInvalidated) {
            try await session.unlockWithBiometrics(reason: "r", now: t0)
        }
        #expect(try await session.biometricStatus(now: t0) == .disabled)
        #expect(try await session.state() == .locked)
    }

    @Test func cancellingKeepsBiometricsOn() async throws {
        try await enrolledAndLocked(at: t0)
        wrapper.unwrapError = .cancelled
        await #expect(throws: BiometricError.cancelled) {
            try await session.unlockWithBiometrics(reason: "r", now: t0)
        }
        #expect(try await session.biometricStatus(now: t0) == .available(.faceID))
    }

    @Test func rotationOnThisDeviceRewrapsTheNewKey() async throws {
        try await enrolledAndLocked(at: t0)
        try await session.unlock(password: password, now: t0)
        _ = try await session.rotateVaultKey(password: password, now: t0)
        await session.lock()

        #expect(store.enrollment?.keyVersion == 2)
        try await session.unlockWithBiometrics(reason: "r", now: t0)
        #expect(try await session.items().map(\.title) == ["Bank"])
    }

    @Test func rotationOnAnotherDeviceRequiresPasswordThenRewraps() async throws {
        try await enrolledAndLocked(at: t0)
        let otherDevice = Self.makeSession(db, wrapper: nil, store: MemoryStore(), clock: clock)
        try await otherDevice.unlock(password: password, now: t0)
        _ = try await otherDevice.rotateVaultKey(password: password, now: t0)

        #expect(try await session.biometricStatus(now: t0) == .passwordRequired(.vaultKeyChanged))
        try await session.unlock(password: password, now: t0)
        await session.lock()

        #expect(try await session.biometricStatus(now: t0) == .available(.faceID))
        try await session.unlockWithBiometrics(reason: "r", now: t0)
        #expect(try await session.items().map(\.title) == ["Bank"])
    }

    @Test func disableRemovesEnrollmentAndDeviceKey() async throws {
        try await enrolledAndLocked(at: t0)
        try await session.disableBiometrics()
        #expect(store.enrollment == nil)
        #expect(wrapper.deviceKey == nil)
        #expect(try await session.biometricStatus(now: t0) == .disabled)
    }
}
