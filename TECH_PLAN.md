# Encipher — Technical Development Plan (macOS & iOS)

**Product:** Encipher Password Manager
**Author:** Encore
**Revision:** v2 (audited — see §10 for what changed and why)
**Target Platforms:** macOS 14.0+, iOS 17.0+
**Tech Stack:** Swift 5.10+ (Swift 6 language mode where practical), SwiftUI, CryptoKit, Security.framework, LocalAuthentication, AuthenticationServices, CloudKit (`CKSyncEngine`), GRDB (SQLite), swift-sodium (Argon2id)

**Product vision:** One vault, every Apple device. Add or change a password on the Mac and it is on the iPhone seconds later; AutoFill works everywhere Safari and apps ask for a login; nobody — including Apple and us — can read the vault. Later: share selected items with family or teammates.

---

## 1. System Architecture Overview

Zero-knowledge, local-first. All crypto happens on device. CloudKit is an **untrusted** relay for ciphertext: the design must stay safe even if the iCloud account or CloudKit data is compromised.

```text
+-------------------------------------------------------------------+
|                        UI Layer (SwiftUI)                         |
|   [ macOS App + MenuBarExtra ]        [ iOS App ]                 |
+---------------------------------+---------------------------------+
                                  |
+---------------------------------v---------------------------------+
|              AutoFill Extension (shares App Group + Keychain)     |
|   ASCredentialProviderViewController: passwords, passkeys, OTP    |
|   (reads local DB; writes are queued for the main app to sync)    |
+---------------------------------+---------------------------------+
                                  |
+---------------------------------v---------------------------------+
|                    EncipherKit — Core Domain                      |
|  VaultSession (actor): key lifecycle, auto-lock                   |
|  ItemService: CRUD, search index (in-memory, built on unlock)     |
|  TOTP, PasswordGenerator, DomainMatcher (Public Suffix List)      |
+----------------+---------------------------------+----------------+
                 |                                 |
+----------------v----------------+ +--------------v----------------+
|        Crypto                   | |     Persistence & Sync        |
|  Argon2id (libsodium) → MEK     | |  GRDB/SQLite in App Group     |
|  AES-256-GCM + AAD (items)      | |  (ciphertext only, WAL)       |
|  Secure Enclave P-256 (bio wrap)| |  CKSyncEngine, 1 zone / vault |
+---------------------------------+ +-------------------------------+
```

**Process rule:** only the main app runs `CKSyncEngine`. The extension never talks to CloudKit; it reads the local DB and appends to a local outbox that the app drains on next launch / background refresh.

---

## 2. Cryptographic & Security Design

### 2.1 Key Hierarchy

| Key | Origin | Stored where | Purpose |
|---|---|---|---|
| Master Password | User | Nowhere | Input to KDF |
| `MEK` (256-bit) | Argon2id(password, `kdfSalt`, `kdfParams`) | Memory only, during unlock | Unwraps `VK` |
| `RK` Recovery Key (≥128-bit random, shown once) | CSPRNG at onboarding | Printed by user | Unwraps `VK` via HKDF-SHA256 (high entropy → no slow KDF needed) |
| `VK` Vault Key (256-bit) | `SymmetricKey(size: .bits256)` once per vault | Wrapped only | Encrypts item payloads |
| `BK` Biometric wrap key | Secure Enclave P-256 key, per device | Secure Enclave (non-exportable) | Wraps `VK` for Face ID / Touch ID unlock |

**Vault header record** (one per vault, synced, plaintext except the wraps):

```swift
struct VaultHeader: Codable {
    let vaultID: UUID
    let formatVersion: Int            // bump on any crypto/schema change
    let kdf: KDFParams                // alg, salt (16 B — libsodium's fixed size), opsLimit, memLimit
    let passwordWrappedVK: Data       // AES.GCM.seal(VK, MEK, aad: vaultID|"pw"|keyVersion|formatVersion)
    let recoveryWrappedVK: Data       // AES.GCM.seal(VK, HKDF(RK), aad: vaultID|"rk"|keyVersion|formatVersion)
    let keyVersion: Int               // increments on VK rotation
    let vaultKeyCheck: Data           // HMAC-SHA256(VK, label|vaultID|keyVersion): proves a VK belongs to this header
}
```

- **Passwords are NFC-normalised before hashing.** macOS and iOS keyboards can produce different Unicode compositions for the same visible password (e.g. `é` vs `e` + combining accent); without normalisation the vault would fail to unlock on the other device.
- KDF params from a synced header are checked against a policy range before use (floor: no silent downgrade; ceiling: no memory exhaustion in the extension).

- **KDF params are fixed per vault and stored in the header.** Every device and the extension must use the same params to derive the same MEK. Choose one param set that fits the most constrained process (the iOS AutoFill extension), benchmark on the oldest supported iPhone, and only raise them later through an explicit re-wrap.
  - Starting point: `memLimit = 64 MiB`, `opsLimit = 3`, `parallelism = 1` (libsodium's Argon2id is single-lane). Target 0.5–1 s unlock on an iPhone XS-class device; verify extension peak memory in Instruments before locking these in.
- **Changing the master password** re-wraps `VK` only. It does **not** revoke access for anyone holding the old password plus an old copy of the header. Offer a separate **"Rotate vault key"** action (new `VK`, re-encrypt all items, bump `keyVersion`) for the "my password leaked" case.
- **Master password strength** is enforced at creation (zxcvbn-style estimator, minimum score), because the wrapped `VK` sits in iCloud and is open to offline guessing if the account is compromised.

### 2.2 Item Encryption

- `AES.GCM.seal(payload, using: VK, nonce: random 96-bit, authenticating: AAD)`
- **AAD = `vaultID || itemID || keyVersion || formatVersion`.** Without AAD, anyone who can write to the CloudKit zone could swap ciphertexts between records (e.g. put the bank login's blob under the shopping-site record) and the app would accept it.
- Random nonces are fine at password-manager volumes (far below the 2³² messages-per-key bound).

### 2.3 Biometric Unlock

The Secure Enclave can hold only P-256 private keys, not arbitrary secrets, so "store `VK` in the Secure Enclave" isn't possible as written. Use the Enclave to *wrap* `VK`:

1. Create a SE key: `kSecAttrTokenIDSecureEnclave`, access control `[.privateKeyUsage, .biometryCurrentSet]`, protection `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, in the shared keychain access group.
2. `bioWrappedVK = SecKeyCreateEncryptedData(publicKey, .eciesEncryptionCofactorVariableIVX963SHA256AESGCM, VK)`; store it locally in the App Group (never synced).
3. Unlock: `LAContext` evaluation → `SecKeyCreateDecryptedData` with the private key → `VK`.
- On macOS, set `kSecUseDataProtectionKeychain = true` so this behaves like iOS.
- Enrollment change (new fingerprint/face) invalidates the key automatically (`.biometryCurrentSet`) → fall back to the master password and re-create it.
- **Password re-entry policy:** after reboot, after biometric invalidation, and if the last master-password unlock was more than 14 days ago. Store `lastPasswordUnlockAt` inside the encrypted local state, not in `UserDefaults`.

### 2.4 Memory Hygiene (honest scope)

Swift `String`, `Data` (copy-on-write) and `SymmetricKey` cannot be reliably zeroed, and SwiftUI `SecureField` keeps its own copies. Treat zeroing as **best effort**:
- Keep secrets in `[UInt8]` / `ContiguousArray` buffers you own and `memset_s` them via `withUnsafeMutableBytes` on lock.
- Minimise lifetime: derive MEK → unwrap VK → drop MEK immediately.
- On lock, drop the `VaultSession`'s decrypted item cache and search index.
- The real protection is the OS sandbox + auto-lock, not zeroing. Don't claim otherwise in marketing.

### 2.5 Auto-Lock

| Trigger | macOS | iOS |
|---|---|---|
| Idle timeout | user input monitor in app | scene-active timer |
| App deactivate / background | optional (off by default) | `scenePhase == .background` + grace (Immediate / 1m / 5m) |
| Screen sleep / device lock | `NSWorkspace.screensDidSleepNotification`, `com.apple.screenIsLocked` | `UIApplication.protectedDataWillBecomeUnavailableNotification` |
| System sleep | `NSWorkspace.willSleepNotification` | n/a |

### 2.6 Clipboard

- **iOS:** `UIPasteboard.general.setItems([...], options: [.localOnly: true, .expirationDate: now + 30s])`. The expiration is enforced by the OS even after the app is suspended.
- **macOS:** there is no `localOnly` option. Mark the item with `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType` (respected by clipboard managers), and clear after 30 s **only if `changeCount` is unchanged** so a later user copy isn't wiped. Document that Universal Clipboard may still carry it to nearby devices on macOS.
- Prefer AutoFill over copy/paste wherever possible.

### 2.7 Logging & Telemetry

- `Logger` with `privacy: .private` as default; a lint/CI grep rejects interpolating `password`, `secret`, `totp`, `payload` into logs.
- No third-party analytics or crash SDKs (keeps the "Data Not Collected" label true). Use MetricKit + TestFlight crash logs only.

---

## 3. Data Schema & Storage

### 3.1 Plaintext Domain Model (memory only)

Model categories as typed payloads instead of one flat struct, so cards and identities don't carry empty `username`/`password` fields and future types can be added without breaking decoding.

```swift
struct VaultItem: Identifiable, Codable {
    let id: UUID
    var title: String
    var content: ItemContent
    var tags: [String]
    var isFavorite: Bool
    var notes: String
    var customFields: [CustomField]
    var passwordHistory: [PasswordHistoryEntry]   // previous values, kept on edit and on sync conflict
    var createdAt: Date
    var modifiedAt: Date
}

enum ItemContent: Codable {
    case login(Login)            // username, password, urls, totp: TOTPConfig?
    case passkey(PasskeyRecord)  // rpID, credentialID, userHandle, privateKey (P-256), username
    case secureNote
    case card(Card)
    case identity(Identity)
}

struct TOTPConfig: Codable { var secret: Data; var algorithm: HashAlg; var digits: Int; var period: Int }  // parsed from otpauth://
```

### 3.2 Encrypted Storage Model (disk & CloudKit)

```swift
struct EncryptedItemRecord: Codable {
    let itemID: UUID
    let vaultID: UUID
    let keyVersion: Int
    let formatVersion: Int
    let payload: Data            // nonce(12) | ciphertext | tag(16)
    let isDeleted: Bool          // tombstone
    var ckSystemFields: Data?    // archived CKRecord system fields (change tag) — required by CKSyncEngine
}
```

Plaintext metadata that unavoidably leaks to CloudKit: record count, approximate sizes, modification times, tombstone flags. `title`, URLs, usernames, `modifiedAt` all stay inside `payload`.

**Size limit:** a CKRecord is capped at 1 MB. Attachments (if ever added) go in encrypted `CKAsset`s, not in `payload`.

### 3.3 Local Storage (GRDB, not SwiftData)

- Pick **GRDB**. SwiftData adds nothing for opaque blobs and is hard to share safely with an extension.
- DB at `containerURL(forSecurityApplicationGroupIdentifier:)/vault.sqlite`, WAL mode, `NSFileProtectionCompleteUntilFirstUserAuthentication` (the extension must open it while the phone is locked-but-unlocked-once).
- **Prevent the iOS `0xdead10cc` crash:** holding a SQLite lock in a shared container when the app suspends gets the app killed. Enable GRDB's `observesSuspensionNotifications` and post `Database.suspendNotification` on background.
- Tables: `vault_header`, `items`, `outbox` (pending local changes), `sync_state` (serialized `CKSyncEngine.State`).
- Migrations via `DatabaseMigrator` from day one.

### 3.4 Identifiers (decided)

| Thing | Value |
|---|---|
| Bundle ID | `com.ekohe.encipher` (AutoFill: `com.ekohe.encipher.autofill`) |
| App Group | `group.com.ekohe.encipher` (on macOS it must be backed by a provisioning profile — otherwise macOS 15+ shows a "wants to access data from other apps" prompt) |
| Keychain access group | `$(AppIdentifierPrefix)com.ekohe.encipher.shared` |
| CloudKit container | `iCloud.com.ekohe.encipher` |

---

## 4. Sync Design (CKSyncEngine)

### 4.1 Zones

- **One `CKRecordZone` per vault** in the private database (`vault-<uuid>`). Personal vault is the first one. This costs nothing now and is what makes sharing (§6) possible later — `CKShare` works on whole zones.
- Records: `VaultHeader` (1 per zone), `Item` (1 per item).

### 4.2 Conflict Resolution

Plain last-writer-wins on a client `updatedAt` is unsafe for a password manager (device clock skew; a silently overwritten *new* password = user locked out of an account).

- Detect conflicts with CloudKit's server change tag (`serverRecordChanged` on send).
- On conflict: decrypt both versions, keep the newer by `modifiedAt` as the live item, and **push the losing password into `passwordHistory`** so nothing is ever lost. Field-level merge for non-secret fields (tags, favourites) where trivial.
- `VaultHeader` conflicts (e.g. password changed on two devices) → server wins, prompt for the current master password.

### 4.3 Tombstones

- Deleted items keep a tombstone for **≥ 90 days** before pruning; a device offline longer than that does a full re-fetch rather than resurrecting deleted items.
- Soft-deleted items show in a "Recently Deleted" view for 30 days.

### 4.4 Account & Device Edge Cases

| Event | Behaviour |
|---|---|
| No iCloud account / iCloud Drive off | Local-only vault; banner explains sync is off |
| iCloud sign-out | Keep the local vault, stop syncing, do not delete |
| Different iCloud account signs in | Never merge two accounts' vaults; ask the user (keep local only / replace with new account's vault) |
| New device | Fetch `VaultHeader` → master password (or recovery key) → set up biometric wrap locally |
| Zone deleted from another device ("reset vault") | Confirm before deleting local data |
| `quotaExceeded`, `networkUnavailable`, `requestRateLimited` | Retry with engine's back-off; surface status in Settings |

### 4.5 Extension writes

Items saved from AutoFill go to `outbox` (encrypted). The main app drains the outbox into `CKSyncEngine.state.add(pendingRecordZoneChanges:)` at launch and in a `BGAppRefreshTask`.

---

## 5. AutoFill

- **Passwords:** `ASPasswordCredentialIdentity` per (domain, username) registered in `ASCredentialIdentityStore`. Note: the identity store holds **service identifiers and usernames in plaintext** (OS-protected) so QuickType can suggest them while the vault is locked. Make this a user setting ("Show suggestions while locked").
- **Passkeys (iOS 17 / macOS 14 provider APIs):** `ASPasskeyCredentialIdentity`, `prepareInterfaceToProvideCredential(for: ASCredentialRequest)`, `prepareInterface(forPasskeyRegistration:)`. In 2026, a password manager without passkeys is not competitive with Apple's own Passwords app.
- **One-time codes (iOS 18 / macOS 15+):** `ASOneTimeCodeCredentialIdentity`, gated with `if #available`.
- **Domain matching:** use the **Public Suffix List** to compute eTLD+1 (`accounts.google.com` → `google.com`, but `alice.github.io` ≠ `bob.github.io`). Naive "ends with" matching leaks credentials across tenants on shared hosting. Offer per-item match mode (domain / exact host / starts-with). Ship the PSL in the bundle and refresh it per release.
- Extension unlock: biometric path first (SE decrypt, near-zero memory); master-password path must fit Argon2 params (see §2.1).

---

## 6. Sharing Between People (v1.1 — design constraints now)

If "share among" means sharing items with family or teammates, it needs public-key crypto; it can't be done safely with `VK` alone.

- Each user gets an **identity key pair** (Curve25519 for key agreement + Ed25519 for signing), private half wrapped by their `VK`.
- A **shared vault** = its own zone with its own `VK_shared`, wrapped to each member's public key (HPKE, `CryptoKit.HPKE` on iOS 17+).
- Transport: owner creates a `CKShare` on the zone; participants read it from their **shared** database (`CKSyncEngine` supports shared DB).
- **Key verification is mandatory:** CloudKit delivers the public keys, so a malicious relay could substitute its own. Show a short safety code / QR to compare in person before the first share.
- Removing a member = rotate `VK_shared` and re-encrypt that vault (they may have already copied what they saw).
- **What to do in v1:** per-vault zones (§4.1), `vaultID` in AAD (§2.2), `keyVersion` on every record. That's enough to add sharing without a migration.

---

## 7. Xcode Project Structure

```text
Encipher/
├── project.yml                      # XcodeGen spec → Encipher.xcodeproj (generated, not committed)
├── Config/Base.xcconfig             # includes git-ignored Signing.local.xcconfig (DEVELOPMENT_TEAM)
├── Apps/
│   ├── Encipher/                    # app target (iOS + macOS)
│   │   ├── Onboarding/              # create vault, recovery key
│   │   ├── VaultList/               # search, list
│   │   ├── ItemDetail/              # view/copy/edit, TOTP ring, password history
│   │   ├── Generator/
│   │   └── Services/                # clipboard, lock triggers, credential identity indexer
│   ├── EncipherAutoFill/            # ASCredentialProviderExtension (iOS + macOS)
│   └── Shared/                      # compiled into both: unlock view, vault environment
└── Packages/EncipherKit/            # local SPM package
    ├── Sources/EncipherCrypto/      # KDF, AEAD, recovery key, vault keyring
    ├── Sources/EncipherModels/      # items, encrypted record codec
    ├── Sources/EncipherStorage/     # GRDB store, migrations, pending changes
    ├── Sources/EncipherVault/       # VaultSession (unlock, CRUD, search, auto-lock, rotation)
    ├── Sources/EncipherUtilities/   # TOTP, Base32, otpauth, generator
    ├── Sources/EncipherAutoFillCore/# Public Suffix List, domain matcher
    ├── Sources/EncipherSync/        # (Phase 3) CKSyncEngine delegate, conflict resolver
    └── Tests/
```

Splitting EncipherKit into modules keeps the extension binary small (it doesn't need `EncipherSync`).

---

## 8. Development Milestones

Timeline assumes one experienced iOS/macOS engineer. The original 10 weeks did not include passkeys, sync edge cases, or security review; 14 weeks is realistic.

### Phase 0: Decisions & Setup (Week 1)
- [ ] Confirm bundle IDs / App Group / CloudKit container (§3.4) and create them in the developer portal.
- [ ] Workspace, local package, CI (xcodebuild test for both platforms), SwiftLint + secret-logging lint.
- [ ] Pin dependencies (swift-sodium, GRDB) by exact version; record checksums.

### Phase 1: Crypto Core & Storage (Weeks 2–3)
- [x] Argon2id via swift-sodium (verified against reference-implementation vector).
- [ ] Benchmark Argon2id params on oldest supported iPhone + inside a test extension.
- [x] AEAD with AAD; `VaultHeader` create/unlock/change-password/regenerate-recovery; recovery key (Crockford Base32, 32-bit checksum).
- [x] Typed `VaultItem` model + `ItemCodec` (seal/open `EncryptedItemRecord`, tombstones).
- [x] Vault-key rotation (new VK + recovery key, all items re-encrypted in one transaction, other devices lock on reload).
- [x] Secure Enclave biometric wrap (iOS + macOS data-protection keychain), enrollment in shared keychain group; password re-entry after restart, 14 days, biometric change, or remote key rotation.
- [ ] Verify Secure Enclave path on a signed device build (simulator has no Secure Enclave).
- [x] GRDB store in App Group, migrations, suspension handling, outbox (`pendingChange`), tombstone pruning, remote-vs-unsent-edit conflict detection.
- [x] `VaultSession` actor: create/unlock (password, recovery key, vault key), in-memory search, CRUD with password history, idle auto-lock + state stream, change password, regenerate recovery key.
- [ ] Wire platform lock triggers (scene phase, screen sleep, protected data) to `VaultSession.lock()` — needs the app target.
- [ ] **Exit:** known-answer tests pass (RFC 9106 Argon2id vectors, NIST GCM vectors); wrong password, tampered ciphertext, and swapped-record (AAD) tests all fail closed; biometric invalidation tested on device.

### Phase 2: Core UI (Weeks 4–6)
- [ ] Onboarding (strength meter, recovery key shown + confirm-typed, print via `UIPrintInteractionController` / `NSPrintOperation`).
- [x] Unlock (auto biometric prompt on iOS/AutoFill, button on macOS, password fallback, 14-day re-entry notice); Settings toggle.
- [ ] `NavigationSplitView` vault list/detail/edit, Recently Deleted, password history.
- [x] TOTP engine: RFC 4648 Base32, `otpauth://` parser, SHA1/256/512, 6–8 digits, countdown — RFC 6238 vectors pass.
- [ ] TOTP UI: live code + ring in ItemDetail, QR scan on iOS.
- [x] Generator engine (CSPRNG via `SecRandomCopyBytes` with rejection sampling; EFF large wordlist bundled).
- [ ] Generator UI sheet.
- [x] macOS `MenuBarExtra` quick-access window + Spotlight-style panel on a global shortcut (Carbon hotkey, sandbox-safe; presets, default ⌥⌘\, conflict detection).
- [ ] **Exit:** full local lifecycle on both platforms; VoiceOver pass on all screens.

### Phase 3: Sync (Weeks 7–9)
*Moved before AutoFill: it decides the record format everything else depends on.*
- [x] `CKSyncEngine` with per-vault zones, state persistence, system-fields archiving, echo suppression.
- [x] Conflict resolver (§4.2): server-changed items parked and merged on unlock (newer wins, loser's password to history, edit beats delete); header conflicts server-wins.
- [x] Account sign-out/switch keeps local data and resets sync metadata; sign-in re-uploads everything.
- [x] Fresh install checks iCloud for an existing vault before offering to create one.
- [x] Outbox drain (pending-change queue → engine) on launch, after local edits and after unlock.
- [x] Background sync on iOS: CloudKit push handling and `BGAppRefreshTask`, resuming the suspended database for the work.
- [x] Vault removed from iCloud: re-upload automatically after an iCloud encryption reset; otherwise ask to keep (re-upload) or delete locally.
- [x] "Another vault found": combine this device's offline-created vault into the iCloud vault and remove the extra one everywhere.
- [ ] Server-side tombstone pruning (local pruning exists).
- [ ] **Exit:** scripted multi-device tests: concurrent edits, offline edit then reconnect, delete-vs-edit, account switch, airplane mode for 2 days. No item or password lost in any case.

### Phase 4: AutoFill & Passkeys (Weeks 10–12)
- [ ] Credential provider extension (iOS + macOS), identity-store indexing on every vault change.
- [x] Password fill.
- [x] Passkeys: ES256 registration ("none" attestation, BE/BS flags, sign count 0) and assertion, verified against python-fido2; passkey identities in the system store; replace on same RP + user handle.
- [x] One-time-code fill (iOS 18 / macOS 15): code identities published, codes offered for the requesting site.
- [x] Create a login from inside AutoFill (generated password, saved and filled immediately).
- [ ] Passkey `excludeCredentials` (iOS 18+), registered AAGUID so sites can name the provider.
- [x] PSL domain matcher with per-URL match mode (domain / host / startsWith / never); tests cover subdomains, `co.uk`, `github.io` tenants, wildcard + exception rules, IPs, ports.
- [ ] Punycode/IDN hosts and app-bundle → domain mapping.
- [ ] **Exit:** Safari + 3 popular native apps fill passwords and passkeys on iOS and macOS; extension peak memory measured and under budget.

### Phase 5: Import/Export & Hardening (Week 13)
- [x] CSV import: Chrome/Edge, Apple Passwords/Safari, Firefox, Bitwarden, 1Password, generic (columns matched by name); one-time codes, notes, favourites, folders/tags; duplicates skipped; plaintext warning + move to Trash.
- [ ] Richer formats: 1Password `.1pux`, Bitwarden JSON (cards, identities, custom fields, passkeys).
- [x] Encrypted backup export/restore: versioned, documented format (docs/BACKUP_FORMAT.md) with its own password + Argon2id, envelope bound as AAD; export requires the master password; restore never overwrites; independent reference decryptor (docs/decrypt_backup.py) verified against real backups.
- [ ] Plaintext CSV export (only if users ask; behind master-password re-authentication).
- [x] Internal security review (independent reviewer, 2026-11-28) — see §11.
- [ ] External audit before public 1.0 marketing claims.

### Phase 6: Release (Week 14)
- [ ] Export compliance: `ITSAppUsesNonExemptEncryption = YES`; uses standard algorithms → expected to qualify for the mass-market exemption — confirm in App Store Connect's questionnaire and with counsel (France distribution may need documentation).
- [ ] Privacy label "Data Not Collected" (valid only if §2.7 holds).
- [ ] TestFlight across both platforms; App Store assets; submit.

---

## 9. Key Risks & Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Forgotten master password | Permanent loss (zero-knowledge) | Recovery key wraps `VK` (§2.1); biometric unlock reduces how often the password is needed, so also nudge periodic password re-entry (§2.3) |
| iCloud account compromise | Offline brute force of wrapped `VK` | Strong Argon2id params, enforced password strength, AAD prevents tampering; rotation path |
| Extension memory limit | Unlock fails inside AutoFill | Single param set sized for the extension (§2.1); biometric path uses SE, almost no memory |
| Sync conflicts / clock skew | Silent loss of new passwords | Server change tags + password history (§4.2) |
| Tombstone pruned too early | Deleted items reappear | ≥ 90-day retention + full re-fetch for stale devices (§4.3) |
| Shared-container lock on suspend | iOS kills app (`0xdead10cc`) | GRDB suspension handling (§3.3) |
| Phishing via bad domain match | Credentials filled on attacker subdomain | Public Suffix List + per-item match mode (§5) |
| Format change later | Can't read old data | `formatVersion` / `keyVersion` on every record; migrations from day one |
| Competition from Apple Passwords | Low adoption | Differentiate on: cross-person sharing, TOTP + passkeys in one place, import tools, macOS menu-bar speed |

---

## 10. Audit Notes (v1 → v2)

**Correctness / security fixes**
1. **"VK released from the Secure Enclave" was wrong** — the Enclave stores only P-256 keys. Replaced with an SE key that wraps `VK` (§2.3).
2. **"Lower Argon2 memory inside the extension" would break unlock** — different params derive a different MEK. Params are now fixed per vault and sized for the extension (§2.1).
3. **No AAD on item encryption** — anyone with write access to the CloudKit zone could swap blobs between records. Added AAD binding vault, item, and key version (§2.2).
4. **Last-writer-wins on device timestamps** could silently drop a newly changed password. Now: server change tags + password history (§4.2).
5. **Recovery key had nowhere to live** — added `recoveryWrappedVK` to a synced `VaultHeader`, along with salt and KDF params (§2.1).
6. **Password change was described as if it revoked access** — it doesn't; added an explicit key-rotation operation (§2.1).
7. **Memory zeroing was overstated** — Swift strings and `SymmetricKey` can't be reliably wiped; rewritten as best effort (§2.4).
8. **macOS clipboard has no `localOnly`** — split per-platform behaviour; don't wipe a later user copy (§2.6).
9. **Naive domain matching** (`accounts.google.com` → `google.com`) needs the Public Suffix List to avoid cross-tenant leaks (§5).
10. **iOS lock triggers** referenced macOS-only `NSWorkspace` APIs; added the iOS equivalents (§2.5).

**Gaps filled**
11. Passkeys and OTP AutoFill — expected of any 2026 password manager (§5).
12. Extension ↔ app DB concurrency and the `0xdead10cc` suspension crash (§3.3); the extension no longer touches CloudKit (§4.5).
13. iCloud account sign-out / switch / no-account behaviour (§4.4).
14. Tombstone retention policy (§4.3); CKRecord 1 MB limit (§3.2).
15. Versioning (`formatVersion`, `keyVersion`) on every record.
16. **Sharing between people** was absent from the vision; added a v1.1 design and the v1 constraints that keep it possible (§6).
17. Typed item model instead of one flat struct; password history (§3.1).
18. Identifier decisions (bundle / App Group differences on macOS) moved to Phase 0 (§3.4).

**Plan changes**
19. Picked GRDB over "SwiftData / SQLite"; swift-sodium over Argon2Swift (better maintained, ships libsodium).
20. Sync moved ahead of AutoFill (it fixes the record format).
21. "100% coverage" replaced with known-answer vectors + fail-closed tests, which say more about crypto correctness.
22. Timeline 10 → 14 weeks to cover passkeys, sync edge cases, and security review.
23. Export-compliance line softened: `YES` is correct, but the exemption is to be confirmed, not assumed.

---

## 11. Security Review (2026-11-28)

Independent review against an untrusted-iCloud threat model. All findings below were confirmed in code; fixes are covered by tests (`MaliciousServerTests` reproduces each sync attack through real CloudKit record mapping).

| Finding | Severity | Resolution |
|---|---|---|
| Synced header could be replaced by an older one (rollback of password change / recovery key / rotation) | High | Header `revision`; `vaultKeyCheck` is an HMAC over every header field; older headers refused and ours re-sent; newer unverified headers kept with the previous trusted header as fallback, verified at unlock/reload; old password refused after a genuine change elsewhere |
| Server-supplied version numbers converted with `UInt32(_:)` could crash every unlock | High | Range validation on all records from the server; non-trapping conversions in AAD |
| Unauthenticated tombstones, item replay, one forged record blocking key rotation | High | Item `revision`; tombstones are AEAD-sealed `{revision, deletedAt}`; deleted flag bound in AAD; fetched items wait in an inbox and are applied only after verification (newer accepted, older refused and ours re-uploaded, concurrent edits merged); unverifiable changes stay quarantined and are reported in Settings |
| `startsWith` URL match fooled by `https://bank.com.evil.com` | Medium | Same scheme/host/port plus path boundary; https logins never offered on http |
| Decoy vault injected through sync | Medium | Device pins its vault ID on create/first unlock |
| KDF settings not bound into the password wrap | Medium | Bound in password-wrap AAD and in the header HMAC |
| macOS clipboard outliving the session | Medium | Cleared (if still ours) on lock and on quit |
| Unbounded import/backup file sizes | Low | 20 MB CSV / 50 MB backup limits, checked before reading |
| Silent passkey replacement | Low | Confirmation says "Replace Passkey" |
| Error descriptions logged as public | Low | Logged private; only CloudKit error codes public |
| Tombstones never pruned | Low | Pruned after 90 days on open; re-sealed on key rotation |

Also added: Apple privacy manifests (UserDefaults CA92.1, system boot time 35F9.1) and an iOS app-switcher cover.

**Accepted / open:**
- A malicious server can always deny service (delete records, withhold changes); integrity and confidentiality are the goals, not availability.
- macOS Universal Clipboard can still carry a copied secret to nearby devices for up to 30 s (no `localOnly` on macOS).
- Swift `String`/`SymmetricKey` copies of secrets can't be reliably zeroed (§2.4).
- A fresh install offered "Create Vault" while iCloud is unreachable can still create a second vault; it warns, and the "Combine Vaults" flow merges it once the iCloud vault arrives.
- macOS doesn't lock on app deactivation (idle timer, sleep and screen lock only).
