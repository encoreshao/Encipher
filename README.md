<p align="center">
  <img src="Apps/Encipher/Assets.xcassets/AppIcon.appiconset/icon-mac-128@2x.png" width="128" alt="Encipher app icon">
</p>

<h1 align="center">Encipher</h1>

<p align="center"><strong>One vault for every Apple device. Only you can open it.</strong></p>

---

## Why Encipher

Most people keep their passwords in three places at once: the browser, a notes app, and their memory. None of them is safe, and none of them is there when you need it on the other device.

Encipher is a password manager built only for Mac, iPhone and iPad. Save a login on your Mac and it is on your iPhone seconds later. AutoFill fills it in Safari and in apps. And because everything is encrypted on your device before it goes anywhere, nobody else can read your vault: not Apple, not your iCloud account if it is compromised, and not us.

## What it should feel like

- **Find it, copy it, done.** Search is the first thing on screen. Every result has one-tap buttons for the user name, the password and the verification code, so most visits end without opening an item.
- **Your logins at hand.** The ones you use most sit at the top like passes in Wallet, each in its own colour with the website's real icon, so you recognise them at a glance.
- **Nothing left behind.** Copied passwords clear from the clipboard after 30 seconds, are hidden from clipboard history apps, and on iPhone and iPad never travel to your other devices through Universal Clipboard. The vault locks itself when you step away.
- **Native, not ported.** SwiftUI on every platform, the system font and controls, keyboard shortcuts on the Mac, Face ID and Touch ID where you expect them.

## What it does today

| | |
|---|---|
| **Vault** | Logins, secure notes, passkeys, cards and identities, organised in folders |
| **Sync** | Through your private iCloud database, end-to-end encrypted, on Mac, iPhone and iPad |
| **AutoFill** | Passwords, passkeys and verification codes in Safari and apps |
| **Verification codes** | Built-in authenticator: paste the setup key and the live code sits on the login's pass |
| **Password generator** | Random passwords or word-based passphrases, with a strength reading and a history of the last 50, kept on this device only |
| **Recently Deleted** | Deleted items wait 30 days before they are removed for good, so a slip can be undone |
| **Quick access on Mac** | A menu bar window and a global shortcut to search and copy from any app |
| **Moving in** | Import from Chrome, Edge, Safari / Apple Passwords, Firefox, Bitwarden and 1Password |
| **Backups** | All vaults or just one, in an encrypted backup file in a documented format that can be opened even without Encipher |
| **Moving out** | Export logins and notes as a plain CSV that other password managers can import |
| **Languages** | English, 简体中文, Français and 日本語, with light and dark appearance |
| **Website icons** | Fetched straight from each site, never through a third-party service, and stored encrypted |
| **Browser extension** | Chrome on the Mac: search, fill, copy and verification codes from the toolbar, backed by the Encipher app |

## How it protects you

- **Zero knowledge.** Your master password never leaves your device and is never stored. It unlocks a key that encrypts every item with AES-256-GCM before anything is written to disk or sent to iCloud.
- **Hard to guess, even offline.** The master password is stretched with Argon2id, so a stolen copy of the vault can't be cracked quickly.
- **A way back that only you hold.** At setup you get a recovery key to write down. It is the only way into the vault if you forget the master password. There is no reset by email, because nobody else has a key.
- **Biometrics without shortcuts.** Face ID and Touch ID unlock through a key in the Secure Enclave. The master password is still required after a restart, every 14 days, and whenever the enrolled faces or fingerprints change.
- **Rotate when in doubt.** If a device or your master password may be exposed, rotate the vault key: every item is re-encrypted and your other devices must sign in again.
- **Password health, worked out on your device.** Encipher points out weak, reused and old passwords. Checking them against known breaches is off until you turn it on, and sends only the first five characters of each password's hash.
- **Updates when you ask.** Checking the App Store for a new version is manual unless you turn on the daily check, and sends nothing about you or your vault.
- **No tracking.** No analytics, no accounts, no servers of our own, so the App Store privacy label can honestly say "Data Not Collected".

The full design, including the key hierarchy, sync conflict handling and threat model, is in [TECH_PLAN.md](TECH_PLAN.md). The backup file format is documented in [docs/BACKUP_FORMAT.md](docs/BACKUP_FORMAT.md) with a reference decryptor.

## Where it is going

1. **Release 1.0** on the Mac and iOS App Stores, after an external security audit.
2. **Sharing.** Share chosen items or a whole folder with family or teammates, still end-to-end encrypted.
3. **More ways in.** Import 1Password `.1pux` and Bitwarden JSON with every field.

## Who it is for

People who live on Apple devices and want a password manager that feels like part of the system: fast to use, calm to look at, and private by construction rather than by promise.

---

## For developers

Encipher is written in Swift and SwiftUI. It targets macOS 14 and iOS 17, and uses CryptoKit, CloudKit (`CKSyncEngine`), GRDB and libsodium.

### Layout

| Path | What |
|---|---|
| `Packages/EncipherKit` | Core Swift package: crypto, models, storage, vault session, sync, TOTP, generator, AutoFill matching |
| `Apps/Encipher` | SwiftUI app (iOS + macOS) |
| `Apps/EncipherBrowserHelper` | Native messaging helper that connects Chrome to the app |
| `Apps/EncipherAutoFill` | AutoFill credential provider extension (iOS + macOS) |
| `Apps/Shared` | Code compiled into both the app and the extension, including the brand mark |
| `Apps/EncipherUITests` | UI tests for onboarding, items, folders and settings |
| `Web/apps/extension` | Chrome extension (TypeScript, Manifest V3); `npm run build` writes `dist/chromium` |
| `scripts/render-app-icon.sh` | Renders the app icons from `Apps/Shared/BrandMark.swift` |
| `project.yml` | XcodeGen spec; the `.xcodeproj` is generated, not committed |
| `docs/BACKUP_FORMAT.md` | Encrypted backup format, with a reference decryptor (`docs/decrypt_backup.py`) |

### Setup

1. Install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Create `Config/Signing.local.xcconfig` (git-ignored) with your team:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```
   Without a team the app still builds and runs for UI work, using a separate debug vault. iCloud sync, Face ID / Touch ID and AutoFill need a signed build.
3. Generate and open the project:
   ```
   xcodegen generate
   open Encipher.xcodeproj
   ```

Re-run `xcodegen generate` after adding or moving files.

4. Turn on the secret-scanning commit hook (needs `brew install gitleaks`):
   ```
   git config core.hooksPath scripts/git-hooks
   ```
   It blocks any commit that contains a key or token, then runs your global git hooks as usual.

### Upgrades never lose data

- The vault lives outside the app bundle, so installing a new build only replaces the app.
  `scripts/install-mac.sh` (add `--signed` once signing works) also copies the vault aside first.
- Before any database schema upgrade, and otherwise once a day, the app snapshots the encrypted
  vault into a `Snapshots` folder next to it, keeping the newest seven.
- The first signed build copies a vault made by an unsigned build into the shared container,
  never replacing one that already holds a vault, and leaves the original in place.
- Rules for changes: database changes are new migrations, never edits to old ones; new item
  fields must be optional or have defaults (see `VaultItem.init(from:)`); a format change adds a
  new fixture to `Tests/EncipherVaultTests/Fixtures` while every old fixture must keep opening
  (`UpgradeCompatibilityTests`).
- Older app versions keep item types they don't know intact (`ItemContent.unsupported`), but
  still drop unknown fields on known types. Keeping those must ship one release before any
  feature that adds such a field.

### Tests

```
cd Packages/EncipherKit
swift test
```

UI tests run against an isolated debug vault:

```
# iOS simulator
xcodebuild -project Encipher.xcodeproj -scheme Encipher \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO test

# macOS without a team: ad-hoc signed, entitlements left out
xcodebuild -project Encipher.xcodeproj -scheme Encipher -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS= \
  ENABLE_HARDENED_RUNTIME=NO test
```

## License

Encipher is released under the [Apache License 2.0](LICENSE).
