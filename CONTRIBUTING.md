# Contributing to Encipher

Thanks for helping. Encipher is a password manager, so the bar for changes is high, but the process is simple.

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you start

- **Bugs:** open an issue with the steps to reproduce it, what you expected and what happened, and your platform and version.
- **Security problems:** do not open an issue. Follow [SECURITY.md](SECURITY.md) instead.
- **Features and larger changes:** open an issue first so we can agree on the approach before you write code. This matters most for anything that touches cryptography, storage formats or sync.

## Setting up

Follow the [developer setup in the README](README.md#setup). In short:

```
brew install xcodegen gitleaks
xcodegen generate
open Encipher.xcodeproj
git config core.hooksPath scripts/git-hooks
```

The last line turns on the commit hook that blocks keys and tokens from being committed. Please keep it on.

You can build and run without an Apple developer team: unsigned builds use a separate debug vault. iCloud sync, Face ID / Touch ID and AutoFill need a signed build (see the README).

## Making a change

1. Fork the repository and create a branch from `main`.
2. Keep each pull request to one change. Small pull requests are reviewed faster.
3. Add or update tests for what you changed.
4. Run the tests (below) and make sure they pass.
5. Open a pull request that says what changed and why, and how you tested it. Add screenshots for visible changes, on both macOS and iOS when both are affected.

### Tests

```
cd Packages/EncipherKit
swift test
```

UI changes should also pass the UI tests. The commands for the iOS simulator and for macOS are in the [README](README.md#tests).

## Rules for the code

### Security

- **Never log secrets.** Use `Logger` with the default `.private` privacy, and never interpolate passwords, keys, verification codes or encrypted payloads into a log message.
- **No analytics, tracking or crash-reporting SDKs**, and no network calls to third-party services. Website icons are fetched straight from each site.
- **Cryptography changes need discussion first.** Anything touching key derivation, key wrapping, item encryption, associated data or the backup format must update [TECH_PLAN.md](TECH_PLAN.md) and, for the backup format, [docs/BACKUP_FORMAT.md](docs/BACKUP_FORMAT.md) and its reference decryptor.
- **New dependencies need a strong reason.** Every dependency is code that can read the vault.

### Never lose user data

- Database changes are **new migrations**. Never edit a migration that has shipped.
- New item fields must be optional or have a default, so older vaults still decode (see `VaultItem.init(from:)`).
- If you change a stored format, add a new fixture to `Packages/EncipherKit/Tests/EncipherVaultTests/Fixtures`. Every existing fixture must keep opening (`UpgradeCompatibilityTests`).

### Style

- Follow the existing code: SwiftUI, the system font and controls, and the patterns already used for the platform you are working on.
- Prefer clear names to comments. Add a short comment only where the reason for the code is not obvious.
- **Localization:** user-facing text goes in `Apps/Shared/Localizable.xcstrings` (or `Apps/Encipher/InfoPlist.xcstrings` for system prompts). Encipher ships in English, Simplified Chinese, French and Japanese. If you can't translate a new string, say so in the pull request and we will fill it in.
- Re-run `xcodegen generate` after adding or moving files. The `.xcodeproj` is generated and not committed.

### Commit messages

Write one sentence that says what the change does, starting with a verb, for example:

```
Open a vault drawer on iPhone by swiping right on the home screen
```

Leave out issue numbers and prefixes such as `feat:`. Put any extra explanation in the commit body.

## License

By contributing, you agree that your contributions are licensed under the [Apache License 2.0](LICENSE), the same license as the project.
