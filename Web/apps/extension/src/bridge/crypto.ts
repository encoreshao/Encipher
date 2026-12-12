import { PROTOCOL_VERSION } from "./protocol";

export interface Envelope {
  v: number;
  pairID: string;
  seq: number;
  nonce: string;
  ciphertext: string;
}

const encoder = new TextEncoder();

export const b64 = {
  encode(bytes: Uint8Array): string {
    let text = "";
    for (const byte of bytes) text += String.fromCharCode(byte);
    return btoa(text);
  },
  decode(text: string): Uint8Array {
    return Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  },
};

function concat(...parts: Uint8Array[]): Uint8Array {
  const result = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
  let offset = 0;
  for (const part of parts) {
    result.set(part, offset);
    offset += part.length;
  }
  return result;
}

export async function generateKeyPair(): Promise<CryptoKeyPair> {
  return (await crypto.subtle.generateKey({ name: "X25519" }, false, ["deriveBits"])) as CryptoKeyPair;
}

export async function rawPublicKey(key: CryptoKey): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.exportKey("raw", key));
}

export async function pairingCode(appPublicKey: Uint8Array, extensionPublicKey: Uint8Array, words: string[]): Promise<string[]> {
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", concat(encoder.encode("encipher-pair-v1"), appPublicKey, extensionPublicKey)),
  );
  return [0, 1, 2, 3].map((i) => words[((digest[2 * i] << 8) | digest[2 * i + 1]) % words.length]);
}

/** The extension's side of the key agreement; extractable so it can be stored after pairing. */
export async function sessionKey(privateKey: CryptoKey, appPublicKey: Uint8Array, extensionPublicKey: Uint8Array): Promise<CryptoKey> {
  const peer = await crypto.subtle.importKey("raw", appPublicKey, { name: "X25519" }, false, []);
  const shared = await crypto.subtle.deriveBits({ name: "X25519", public: peer }, privateKey, 256);
  const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits(
    { name: "HKDF", hash: "SHA-256", salt: concat(appPublicKey, extensionPublicKey), info: encoder.encode("encipher-bridge-v1") },
    hkdf,
    256,
  );
  return crypto.subtle.importKey("raw", bits, "AES-GCM", true, ["encrypt", "decrypt"]);
}

function associatedData(direction: "req" | "res", pairID: string, seq: number): Uint8Array {
  const seqBytes = new Uint8Array(8);
  new DataView(seqBytes.buffer).setBigUint64(0, BigInt(seq));
  return concat(encoder.encode(direction), encoder.encode(pairID), seqBytes);
}

export async function seal(
  key: CryptoKey,
  pairID: string,
  seq: number,
  plaintext: Uint8Array,
  direction: "req" | "res" = "req",
  nonce: Uint8Array = crypto.getRandomValues(new Uint8Array(12)),
): Promise<Envelope> {
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: associatedData(direction, pairID, seq) }, key, plaintext),
  );
  return { v: PROTOCOL_VERSION, pairID, seq, nonce: b64.encode(nonce), ciphertext: b64.encode(ciphertext) };
}

export async function open(key: CryptoKey, envelope: Envelope, direction: "req" | "res"): Promise<Uint8Array> {
  return new Uint8Array(
    await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: b64.decode(envelope.nonce), additionalData: associatedData(direction, envelope.pairID, envelope.seq) },
      key,
      b64.decode(envelope.ciphertext),
    ),
  );
}
