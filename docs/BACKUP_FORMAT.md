# Encipher Backup Format (versions 1 and 2)

An Encipher backup (`.encipherbackup`) is a JSON file that holds the items of one vault
(version 1) or of every vault (version 2), encrypted with a password chosen when the backup is made. It is documented so you can always
get your data out, with or without Encipher. [`decrypt_backup.py`](decrypt_backup.py) is a
complete reference decryptor (about 60 lines, using `argon2-cffi` and `cryptography`).

## Envelope

```json
{
  "format": "encipher-backup",
  "version": 1,
  "createdAt": 1800000000123,
  "kdf": {
    "algorithm": "argon2id13",
    "salt": "<base64, 16 bytes>",
    "opsLimit": 3,
    "memLimitBytes": 67108864
  },
  "ciphertext": "<base64>"
}
```

| Field | Meaning |
|---|---|
| `format` | Always `encipher-backup`. |
| `version` | Format version, 1 or 2; only the payload differs. Readers must reject versions they don't know. |
| `createdAt` | Creation time, milliseconds since 1970-01-01 UTC. |
| `kdf` | Argon2id (v1.3) settings: `opsLimit` = iterations, `memLimitBytes` = memory in **bytes**, parallelism 1, 32-byte output. |
| `ciphertext` | `nonce (12 bytes) ‖ AES-256-GCM ciphertext ‖ tag (16 bytes)`. |

## Decryption

1. **Key.** `key = Argon2id(password, salt, t = opsLimit, m = memLimitBytes / 1024 KiB, p = 1, length = 32)`.
   The password is Unicode-normalised to **NFC** and encoded as UTF-8 first.
2. **Associated data.** All integers big-endian:

   ```
   "encipher.backup" 0x00
   version          (uint32)
   kdf.algorithm    (UTF-8) 0x00
   kdf.salt         (16 bytes)
   kdf.opsLimit     (uint32)
   kdf.memLimitBytes(uint32)
   createdAt        (int64)
   ```

   Changing any envelope field therefore makes decryption fail.
3. **Decrypt** with AES-256-GCM using the key, the first 12 bytes as nonce, and the associated data.
   A wrong password and a modified file fail the same way (authentication error).

## Payload

The plaintext is JSON. Version 1 is `{ "items": [ … ] }`. Version 2 is `{ "vaults": [ … ] }`, in display order, each:

| Field | Type |
|---|---|
| `profile` | `{vaultID, name, colorIndex, website?, logoURL?, sortOrder?}`; never the vault's key |
| `isMain` | bool; true for the vault that opens with the master password |
| `items` | array of items |

Backups made by Encipher 0.1.0 are version 1 and hold every vault's items in one list.

Each item:

| Field | Type |
|---|---|
| `id` | UUID string |
| `title`, `notes` | string |
| `folder?` | string; absent when the item isn't in a folder |
| `content` | one of the forms below |
| `tags` | array of strings |
| `isFavorite` | bool |
| `customFields` | array of `{label, value, isConcealed}` |
| `passwordHistory` | array of `{password, retiredAt}` |
| `createdAt`, `modifiedAt`, `retiredAt` | integer milliseconds since 1970 UTC |
| `revision` | integer, increases with every saved change |
| `ignoredWarnings?` | array of dismissed password warnings: `breached`, `reused`, `weak`, `old` |

Items may contain fields that aren't listed here, written by a newer version. Keep them when rewriting a backup.

`content` has a single key naming the item type, holding its fields under `_0`:

| Type | Fields |
|---|---|
| `login` | `username`, `password`, `urls` (array of `{value, matchMode?}`), `totp?` (`{secret: base64, algorithm: sha1/sha256/sha512, digits, period}`) |
| `passkey` | `relyingPartyID`, `credentialID` (base64), `userHandle` (base64), `username`, `privateKey` (base64, raw 32-byte P-256 scalar) |
| `card` | `cardholderName`, `number`, `expiryMonth?`, `expiryYear?`, `securityCode` |
| `identity` | `fullName`, `email`, `phone`, `address` |
| `secureNote` | `{}` (the text is in `notes`) |

Binary values are standard base64. Field order is not significant.

## Security notes

- The backup password is independent of the master password; a backup made today stays
  readable with that password even after the master password changes.
- Encipher refuses to read backups whose `kdf` settings are below its minimum
  (`opsLimit` < 2 or memory < 32 MiB), so a modified file can't trick it into a weak derivation.
- The decrypted payload, and the output of `decrypt_backup.py`, contain every secret in plain text.
