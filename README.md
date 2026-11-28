# Encipher

Zero-knowledge password manager for macOS and iOS. Architecture and roadmap: [TECH_PLAN.md](TECH_PLAN.md).

## Layout

| Path | What |
|---|---|
| `Packages/EncipherKit` | Core Swift package: crypto, models, storage, vault session, TOTP, generator, AutoFill matching |
| `Apps/Encipher` | SwiftUI app (iOS + macOS) |
| `Apps/EncipherAutoFill` | AutoFill credential provider extension (iOS + macOS) |
| `Apps/Shared` | Code compiled into both the app and the extension |
| `project.yml` | XcodeGen spec; the `.xcodeproj` is generated, not committed |
| `docs/BACKUP_FORMAT.md` | Encrypted backup format, with a reference decryptor (`docs/decrypt_backup.py`) |

## Setup

1. Install Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. Create `Config/Signing.local.xcconfig` (git-ignored) with your team:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```
3. Generate and open the project:
   ```
   xcodegen generate
   open Encipher.xcodeproj
   ```

Re-run `xcodegen generate` after adding or moving files.

## Tests

```
cd Packages/EncipherKit
swift test
```

UI tests (vault creation, adding a login, lock and unlock) run against an isolated debug database:

```
# iOS simulator
xcodebuild -project Encipher.xcodeproj -scheme Encipher \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO test

# macOS without a team: ad-hoc signed, entitlements left out
xcodebuild -project Encipher.xcodeproj -scheme Encipher -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS= \
  ENABLE_HARDENED_RUNTIME=NO test
```
