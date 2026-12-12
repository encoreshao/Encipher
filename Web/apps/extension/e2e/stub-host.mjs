import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { b64, generateKeyPair, open, rawPublicKey, seal } from "../src/bridge/crypto.ts";

const [statePath, logPath] = process.argv.slice(2);
const encoder = new TextEncoder();
const ITEM = { itemID: "6f1c2a4e-8b3d-4c1a-9e2f-0a1b2c3d4e5f", vaultID: "v1", vaultName: "Personal", vaultColorIndex: 0, title: "Stub Login", username: "alice@example.com", url: "http://127.0.0.1", hasTOTP: true };
const SECOND = { ...ITEM, itemID: "0b6e1f7a-2c4d-4e8f-9a1b-3c5d7e9f1a2b", title: "Second Login", username: "bob@example.com" };
const VALUES = { username: "alice@example.com", password: "correct horse battery staple", totp: "123456" };

function send(message) {
  const body = Buffer.from(JSON.stringify(message));
  const header = Buffer.alloc(4);
  header.writeUInt32LE(body.length);
  process.stdout.write(Buffer.concat([header, body]));
}

async function deriveKey(privateKey, appPublicKey, extensionPublicKey) {
  const peer = await crypto.subtle.importKey("raw", extensionPublicKey, { name: "X25519" }, false, []);
  const shared = await crypto.subtle.deriveBits({ name: "X25519", public: peer }, privateKey, 256);
  const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveBits"]);
  const salt = new Uint8Array([...appPublicKey, ...extensionPublicKey]);
  const bits = await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt, info: encoder.encode("encipher-bridge-v1") }, hkdf, 256);
  return new Uint8Array(bits);
}

async function pair(message) {
  const keys = await generateKeyPair();
  const appPublicKey = await rawPublicKey(keys.publicKey);
  const pairID = crypto.randomUUID();
  send({ v: 1, type: "pairing", pairID, publicKey: b64.encode(appPublicKey) });
  const raw = await deriveKey(keys.privateKey, appPublicKey, b64.decode(message.publicKey));
  writeFileSync(statePath, JSON.stringify({ pairID, key: b64.encode(raw) }));
  // Leaves the words on screen long enough for the test to read them.
  setTimeout(() => send({ v: 1, type: "paired", pairID }), 1500);
}

const ownHost = (origin) => {
  try {
    return new URL(origin).hostname === "127.0.0.1";
  } catch {
    return false;
  }
};

// Kept on disk so a restarted host still knows what earlier tests saved.
const vaultPath = `${statePath}.vault`;
const vault = existsSync(vaultPath) ? JSON.parse(readFileSync(vaultPath, "utf8")) : { logins: [{ itemID: ITEM.itemID, username: VALUES.username, password: VALUES.password }], never: [] };
const keep = () => writeFileSync(vaultPath, JSON.stringify(vault));
const same = (a, b) => a.trim().toLowerCase() === b.trim().toLowerCase();

function saveCheck({ origin, username = "", password = "" }) {
  if (!password || !ownHost(origin) || vault.never.includes(new URL(origin).hostname)) return { action: "none" };
  const login = vault.logins.findLast((l) => same(l.username, username));
  if (!login) return { action: "save" };
  return login.password === password ? { action: "none" } : { action: "update", itemID: login.itemID };
}

function answer(request) {
  switch (request.type) {
    case "status":
      return { state: "unlocked", appVersion: "stub" };
    case "suggestions":
      if (!ownHost(request.origin)) return { items: [] };
      return { items: existsSync(`${statePath}.two`) ? [ITEM, SECOND] : [ITEM] };
    case "search":
      return { items: [ITEM] };
    case "reveal":
      if (!ownHost(request.origin)) return { ok: false, error: "declined" };
      return { values: Object.fromEntries((request.fields ?? []).map((field) => [field, request.itemID === SECOND.itemID && field === "username" ? SECOND.username : VALUES[field]])) };
    case "saveCheck":
      return saveCheck(request);
    case "vaults":
      return { vaults: [{ vaultID: "v2", name: "Work", colorIndex: 2, isCurrent: false }, { vaultID: "v1", name: "Personal", colorIndex: 0, isCurrent: true }] };
    case "save": {
      if (!request.password) return { ok: false, error: "badRequest" };
      const login = { itemID: crypto.randomUUID(), username: request.username ?? "", password: request.password };
      vault.logins.push(login);
      keep();
      return { itemID: login.itemID };
    }
    case "update": {
      const login = ownHost(request.origin) && vault.logins.find((l) => l.itemID === request.itemID);
      if (!login || !request.password) return { ok: false, error: "notFound" };
      login.password = request.password;
      keep();
      return {};
    }
    case "neverSave":
      vault.never.push(new URL(request.origin).hostname);
      keep();
      return {};
    case "generate":
      return { password: `Gen-${crypto.randomUUID().slice(0, 18)}-Aa1!` };
    case "totp":
      return { values: { totp: VALUES.totp }, secondsRemaining: 20 };
    default:
      return {};
  }
}

async function envelope(message) {
  if (!existsSync(statePath)) return send({ v: 1, type: "notPaired" });
  const state = JSON.parse(readFileSync(statePath, "utf8"));
  if (message.pairID !== state.pairID) return send({ v: 1, type: "notPaired" });
  const key = await crypto.subtle.importKey("raw", b64.decode(state.key), "AES-GCM", false, ["encrypt", "decrypt"]);
  const request = JSON.parse(new TextDecoder().decode(await open(key, message, "req")));
  appendFileSync(logPath, `${JSON.stringify(request)}\n`);
  const response = { id: request.id, ok: true, ...answer(request) };
  send(await seal(key, state.pairID, message.seq, encoder.encode(JSON.stringify(response)), "res"));
}

let buffer = Buffer.alloc(0);
let queue = Promise.resolve();
process.stdin.on("data", (chunk) => {
  buffer = Buffer.concat([buffer, chunk]);
  while (buffer.length >= 4 && buffer.length >= 4 + buffer.readUInt32LE(0)) {
    const message = JSON.parse(buffer.subarray(4, 4 + buffer.readUInt32LE(0)).toString());
    buffer = buffer.subarray(4 + buffer.readUInt32LE(0));
    queue = queue.then(() => ("ciphertext" in message ? envelope(message) : message.type === "pair" ? pair(message) : undefined)).catch((error) => appendFileSync(logPath, `error ${error}\n`));
  }
});
process.stdin.on("end", () => process.exit(0));
