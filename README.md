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
