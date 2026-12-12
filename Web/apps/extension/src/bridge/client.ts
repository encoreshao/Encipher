import { b64, generateKeyPair, open, pairingCode, rawPublicKey, seal, sessionKey, type Envelope } from "./crypto";
import { HOST_NAME, PROTOCOL_VERSION, type BridgeRequest, type BridgeResponse, type ConnectionState, type ControlMessage } from "./protocol";

const TIMEOUT_MS = 10_000;
const REVEAL_TIMEOUT_MS = 120_000;
const MAX_BAD_MESSAGES = 3;
const unavailable = (id: number): BridgeResponse => ({ id, ok: false, error: "unavailable" });

interface Pairing {
  privateKey: CryptoKey;
  publicKey: Uint8Array;
  appPublicKey?: Uint8Array;
  pairID?: string;
}

interface Stored {
  pairID?: string;
  key?: string;
  seq?: number;
}

let words: string[] | null = null;
async function wordlist(): Promise<string[]> {
  words ??= (await (await fetch(chrome.runtime.getURL("wordlist.txt"))).text()).split(/\r?\n/).filter(Boolean);
  return words;
}

export class BridgeClient {
  private port: chrome.runtime.Port | null = null;
  private transient: ConnectionState | null = null;
  private pairing: Pairing | null = null;
  private pending = new Map<number, (reply: Envelope | null) => void>();
  private seq: number | null = null;
  private sending: Promise<unknown> = Promise.resolve();
  private badMessages = 0;
  onDisconnect?: () => void;

  get isConnected(): boolean {
    return this.port !== null;
  }

  async state(): Promise<ConnectionState> {
    const transient = this.transient;
    if (transient && transient.kind !== "pairing") this.transient = null;
    if (transient) return transient;
    const stored = (await chrome.storage.local.get(["pairID"])) as Stored;
    return stored.pairID ? { kind: "ready" } : { kind: "unpaired" };
  }

  async pair(): Promise<ConnectionState> {
    const keys = await generateKeyPair();
    this.pairing = { privateKey: keys.privateKey, publicKey: await rawPublicKey(keys.publicKey) };
    this.transient = { kind: "pairing", code: [] };
    const message: ControlMessage = { v: PROTOCOL_VERSION, type: "pair", browser: "Chrome", publicKey: b64.encode(this.pairing.publicKey) };
    this.connect().postMessage(message);
    return this.transient;
  }

  async request(request: BridgeRequest, options: { reuseOnly?: boolean } = {}): Promise<BridgeResponse> {
    const stored = (await chrome.storage.local.get(["pairID", "key", "seq"])) as Stored;
    if (!stored.pairID || !stored.key) return unavailable(0);
    const { pairID } = stored;
    const key = await crypto.subtle.importKey("raw", b64.decode(stored.key), "AES-GCM", false, ["encrypt", "decrypt"]);
    if (this.transient?.kind === "notConnected" || this.transient?.kind === "appUnavailable") this.transient = null;

    // Sends go out one at a time so sequence numbers reach the app in order.
    const sent = this.sending.then(async () => {
      if (options.reuseOnly && !this.port) return { seq: 0, reply: Promise.resolve(null) };
      this.seq = Math.max(this.seq ?? 0, stored.seq ?? 0) + 1;
      const seq = this.seq;
      await chrome.storage.local.set({ seq });
      const envelope = await seal(key, pairID, seq, new TextEncoder().encode(JSON.stringify({ id: seq, ...request })));
      const reply = new Promise<Envelope | null>((resolve) => {
        this.pending.set(seq, resolve);
        setTimeout(() => {
          if (this.pending.delete(seq)) resolve(null);
        }, request.type === "reveal" ? REVEAL_TIMEOUT_MS : TIMEOUT_MS);
      });
      this.connect().postMessage(envelope);
      return { seq, reply };
    });
    this.sending = sent.catch(() => undefined);

    const { seq, reply } = await sent;
    const envelope = await reply;
    if (!envelope) return unavailable(seq);
    try {
      const response = JSON.parse(new TextDecoder().decode(await open(key, envelope, "res"))) as BridgeResponse;
      this.badMessages = 0;
      return response;
    } catch {
      return unavailable(seq);
    }
  }

  private connect(): chrome.runtime.Port {
    if (this.port) return this.port;
    const port = chrome.runtime.connectNative(HOST_NAME);
    port.onMessage.addListener((message: Envelope | ControlMessage) => void this.receive(message));
    port.onDisconnect.addListener(() => {
      if (chrome.runtime.lastError?.message?.includes("not found")) this.transient = { kind: "notConnected" };
      else if (this.transient?.kind === "pairing") this.transient = null;
      this.port = null;
      this.pairing = null;
      this.failPending();
      this.onDisconnect?.();
    });
    this.port = port;
    return port;
  }

  private async receive(message: Envelope | ControlMessage) {
    if ("ciphertext" in message) {
      this.pending.get(message.seq)?.(message);
      this.pending.delete(message.seq);
      return;
    }
    switch (message.type) {
      case "pairing":
        return this.showPairingCode(message);
      case "paired":
        return this.finishPairing(message);
      case "pairDeclined":
        this.pairing = null;
        this.transient = null;
        return;
      case "notPaired":
        await this.forgetPairing();
        return this.failPending();
      case "badMessage":
        if (++this.badMessages >= MAX_BAD_MESSAGES) await this.forgetPairing();
        return this.failPending();
      case "versionMismatch":
        this.transient = { kind: "versionMismatch", update: message.v > PROTOCOL_VERSION ? "extension" : "app" };
        return this.failPending();
      case "appUnavailable":
        this.transient = { kind: "appUnavailable" };
        return this.failPending();
    }
  }

  private async showPairingCode(message: ControlMessage) {
    if (!this.pairing || !message.publicKey || !message.pairID) return;
    this.pairing.appPublicKey = b64.decode(message.publicKey);
    this.pairing.pairID = message.pairID;
    this.transient = { kind: "pairing", code: await pairingCode(this.pairing.appPublicKey, this.pairing.publicKey, await wordlist()) };
  }

  private async finishPairing(message: ControlMessage) {
    const pairing = this.pairing;
    if (!pairing?.appPublicKey || message.pairID !== pairing.pairID) return;
    const key = await sessionKey(pairing.privateKey, pairing.appPublicKey, pairing.publicKey);
    const raw = new Uint8Array(await crypto.subtle.exportKey("raw", key));
    await chrome.storage.local.set({ pairID: pairing.pairID, key: b64.encode(raw), seq: 0 });
    this.seq = 0;
    this.pairing = null;
    this.transient = null;
    this.badMessages = 0;
  }

  private async forgetPairing() {
    await chrome.storage.local.remove(["pairID", "key", "seq"]);
    this.seq = null;
    this.badMessages = 0;
  }

  private failPending() {
    for (const resolve of this.pending.values()) resolve(null);
    this.pending.clear();
  }
}
