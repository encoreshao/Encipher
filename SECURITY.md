# Security Policy

Encipher holds people's passwords, so security reports get priority over everything else.

## Reporting a vulnerability

**Please do not open a public issue for a security problem.**

Report it privately through GitHub: open the [Security tab](https://github.com/encoreshao/Encipher/security) and choose **Report a vulnerability**. Only the maintainers can see the report.

Please include:

- what an attacker can do, and what they need first (physical access, an unlocked device, control of the iCloud account, a malicious website, …)
- the steps to reproduce it, or a proof of concept
- the version or commit, and the platform (macOS or iOS, with its version)

You can expect:

- an acknowledgement within 3 working days
- an assessment and a plan within 14 days
- credit in the release notes once a fix ships, unless you would rather stay anonymous

Please give us a reasonable time to ship a fix before you disclose the problem publicly. We will agree on a date with you.

## Supported versions

Encipher is pre-1.0 and has not had an external security audit yet. Fixes go into the latest release only.

| Version | Supported |
|---|---|
| 0.1.x (latest) | Yes |
| Older | No |

## Scope

These are in scope, among others:

- reading or changing vault contents without the master password, recovery key or enrolled biometrics
- weaknesses in the cryptography: key derivation, key wrapping, item encryption, key rotation and the backup format
- records synced through iCloud that are accepted after being altered, replayed or moved to another vault or item
- AutoFill filling credentials on the wrong website or app
- secrets ending up in logs, crash reports, snapshots, the clipboard beyond its expiry, or anywhere unencrypted on disk
- getting past auto-lock, or biometric unlock still working after it should have been turned off

These are out of scope:

- a device that is already compromised (malware with the user's privileges, a jailbroken device, a debugger attached to an unlocked app)
- a weak master password chosen by the user
- problems in Apple's operating systems or iCloud that Encipher cannot work around (please report those to [Apple](https://security.apple.com))
- the known limitations listed below

## Known limitations

These are documented design limits, not vulnerabilities:

- **Memory zeroing is best effort.** Swift strings and data, `SymmetricKey` and SwiftUI text fields keep copies that cannot be reliably erased. The real protection is the OS sandbox and auto-lock.
- **Universal Clipboard on macOS.** macOS has no way to keep a copied item off nearby devices. Copied passwords are marked as concealed and transient, and cleared after 30 seconds, but may still reach your other devices.
- **No way back without your keys.** If you lose both the master password and the recovery key, the vault cannot be opened by anyone, including us.

The full design and threat model are in [TECH_PLAN.md](TECH_PLAN.md).
