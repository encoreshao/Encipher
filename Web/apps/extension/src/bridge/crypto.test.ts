import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { b64, open, pairingCode, seal, sessionKey } from "./crypto";

const root = new URL("../../../../../", import.meta.url);
const vectors = JSON.parse(readFileSync(new URL("Packages/EncipherKit/Tests/EncipherBridgeTests/Fixtures/bridge-vectors.json", root), "utf8"));
const words = readFileSync(new URL("Packages/EncipherKit/Sources/EncipherUtilities/Resources/eff_large_wordlist.txt", root), "utf8")
  .split(/\r?\n/)
  .filter(Boolean);

const base64url = (text: string) => text.replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const appPub = b64.decode(vectors.appPublicKey);
const extPub = b64.decode(vectors.extensionPublicKey);

async function extensionKey(): Promise<CryptoKey> {
  const privateKey = await crypto.subtle.importKey(
    "jwk",
    { kty: "OKP", crv: "X25519", d: base64url(vectors.extensionPrivateKey), x: base64url(vectors.extensionPublicKey) },
    { name: "X25519" },
    false,
    ["deriveBits"],
  );
  return sessionKey(privateKey, appPub, extPub);
}

describe("bridge crypto matches the Swift side", () => {
  it("derives the same pairing code", async () => {
    expect(await pairingCode(appPub, extPub, words)).toEqual(vectors.pairingCode);
  });

  it("derives the same session key", async () => {
    const raw = new Uint8Array(await crypto.subtle.exportKey("raw", await extensionKey()));
    expect(b64.encode(raw)).toBe(vectors.sessionKey);
  });

  it("seals the same request bytes and opens them", async () => {
    const key = await extensionKey();
    const plaintext = new TextEncoder().encode(vectors.plaintext);
    const envelope = await seal(key, vectors.pairID, vectors.seq, plaintext, "req", b64.decode(vectors.nonce));
    expect(envelope.ciphertext).toBe(vectors.ciphertext);
    expect(new TextDecoder().decode(await open(key, envelope, "req"))).toBe(vectors.plaintext);
  });

  it("rejects a tampered message and a changed sequence number", async () => {
    const key = await extensionKey();
    const envelope = await seal(key, "p", 1, new Uint8Array([1, 2, 3]), "res");
    const bytes = b64.decode(envelope.ciphertext);
    bytes[0] ^= 1;
    await expect(open(key, { ...envelope, ciphertext: b64.encode(bytes) }, "res")).rejects.toThrow();
    await expect(open(key, { ...envelope, seq: 2 }, "res")).rejects.toThrow();
  });
});
