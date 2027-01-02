#!/usr/bin/env python3
"""Decrypt an Encipher backup without Encipher.

    pip install argon2-cffi cryptography
    python3 decrypt_backup.py "Encipher Backup.encipherbackup" > items.json

Prompts for the backup password (or reads ENCIPHER_BACKUP_PASSWORD). The output is your
vault in plain text: keep it somewhere safe and delete it when done.
See BACKUP_FORMAT.md for the format.
"""
import base64
import getpass
import json
import os
import struct
import sys
import unicodedata

from argon2.low_level import Type, hash_secret_raw
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def associated_data(envelope):
    kdf = envelope["kdf"]
    return (
        b"encipher.backup\x00"
        + struct.pack(">I", envelope["version"])
        + kdf["algorithm"].encode()
        + b"\x00"
        + base64.b64decode(kdf["salt"])
        + struct.pack(">I", kdf["opsLimit"])
        + struct.pack(">I", kdf["memLimitBytes"])
        + struct.pack(">q", envelope["createdAt"])
    )


def decrypt(envelope, password):
    if envelope.get("format") != "encipher-backup" or envelope.get("version") not in (1, 2):
        raise SystemExit("Not a version 1 or 2 Encipher backup.")
    kdf = envelope["kdf"]
    if kdf["algorithm"] != "argon2id13":
        raise SystemExit("Unsupported key derivation: " + kdf["algorithm"])
    key = hash_secret_raw(
        unicodedata.normalize("NFC", password).encode(),
        base64.b64decode(kdf["salt"]),
        time_cost=kdf["opsLimit"],
        memory_cost=kdf["memLimitBytes"] // 1024,
        parallelism=1,
        hash_len=32,
        type=Type.ID,
    )
    sealed = base64.b64decode(envelope["ciphertext"])
    plaintext = AESGCM(key).decrypt(sealed[:12], sealed[12:], associated_data(envelope))
    return json.loads(plaintext)


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    with open(sys.argv[1], encoding="utf-8") as file:
        envelope = json.load(file)
    password = os.environ.get("ENCIPHER_BACKUP_PASSWORD") or getpass.getpass("Backup password: ")
    print(json.dumps(decrypt(envelope, password), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
