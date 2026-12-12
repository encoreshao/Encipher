import type { BridgeClient } from "../bridge/client";
import type { BarMessage, BarResult, BarState, SaveContentMessage } from "../messages";
import { type Frame, TabSessions, toFrame } from "./inline";

const HOLD_MS = 120_000;
const MAX_BAR_HEIGHT = 320;

export interface Held {
  frame: Frame;
  username: string;
  password: string;
  at: number;
  shown?: boolean;
}

interface Typed {
  origin: string;
  value: string;
  at: number;
}

const fresh = <T extends { at: number }>(map: Map<number, T>, tabId: number, now: number): T | undefined => {
  const entry = map.get(tabId);
  if (entry && now - entry.at > HOLD_MS) map.delete(tabId);
  return map.get(tabId);
};

const expire = <T>(map: Map<number, T>, tabId: number, entry: T) => setTimeout(() => map.get(tabId) === entry && map.delete(tabId), HOLD_MS);

/** Captured values live only here, in memory, until answered, the tab closes or two minutes pass. */
export class PendingSaves {
  private held = new Map<number, Held>();
  private usernames = new Map<number, Typed>();

  hold(frame: Frame, creds: { username: string; password: string }, now: number): void {
    const typed = fresh(this.usernames, frame.tabId, now);
    const username = creds.username || (typed?.origin === frame.origin ? typed.value : "");
    const entry = { frame, username, password: creds.password, at: now };
    this.held.set(frame.tabId, entry);
    expire(this.held, frame.tabId, entry);
  }

  /** A two-step sign-in asks for the username on an earlier page, so remember it per tab and origin. */
  typed(frame: Frame, value: string, now: number): void {
    const entry = { origin: frame.origin, value, at: now };
    this.usernames.set(frame.tabId, entry);
    expire(this.usernames, frame.tabId, entry);
  }

  peek(tabId: number, now: number): Held | undefined {
    return fresh(this.held, tabId, now);
  }

  drop(tabId: number): void {
    this.held.delete(tabId);
  }

  forgetTab(tabId: number): void {
    this.held.delete(tabId);
    this.usernames.delete(tabId);
  }

  shouldShow(from: Frame, event: Extract<SaveContentMessage, { kind: "pageReady" | "loginGone" }>, now: number): boolean {
    const held = this.peek(from.tabId, now);
    if (!held || held.shown) return false;
    if (event.kind === "pageReady") {
      if (from.frameId !== 0 || from.documentId === held.frame.documentId) return false;
      // The same site asking for a password again is most likely a failed sign-in, so what was typed is wrong.
      if (event.showsPassword && from.origin === held.frame.origin) {
        this.drop(from.tabId);
        return false;
      }
      return true;
    }
    return from.frameId === held.frame.frameId && from.documentId === held.frame.documentId;
  }
}

interface BarSession {
  tabId: number;
  frameId: number;
  documentId?: string;
  held: Held;
  itemID?: string;
  busy?: boolean;
}

type SaveRouted = { from: "content"; frame: Frame; message: SaveContentMessage } | { from: "savebar"; tabId: number; message: BarMessage };

const hostOf = (origin: string) => new URL(origin).hostname.replace(/^www\./, "");

export function saving(client: Pick<BridgeClient, "state" | "request">) {
  const pending = new PendingSaves();
  const sessions = new TabSessions<BarSession>(() => Date.now());

  const saveCheck = (held: Held) => client.request({ type: "saveCheck", origin: held.frame.origin, username: held.username, password: held.password });

  async function show(tabId: number, top: { frameId: number; documentId?: string }): Promise<void> {
    const held = pending.peek(tabId, Date.now());
    if (!held) return;
    held.shown = true;
    if ((await client.state()).kind !== "ready") return pending.drop(tabId);
    const check = await saveCheck(held);
    const offer = check.ok ? check.action === "save" || check.action === "update" : check.error === "locked";
    if (!offer) return pending.drop(tabId);
    const token = sessions.open({ tabId, ...top, held, itemID: check.itemID });
    await toFrame({ tabId, ...top }, { kind: "showSaveBar", token }).catch(() => undefined);
  }

  function finish(session: BarSession): BarResult {
    if (pending.peek(session.tabId, Date.now()) === session.held) pending.drop(session.tabId);
    return { ok: true };
  }

  async function state(session: BarSession, held: Held): Promise<BarState> {
    const check = await saveCheck(held);
    const host = hostOf(held.frame.origin);
    if (!check.ok && check.error === "locked") return { locked: true, action: "save", host, username: held.username, vaults: [] };
    if (!check.ok || (check.action !== "save" && check.action !== "update")) {
      finish(session);
      return { expired: true };
    }
    session.itemID = check.itemID;
    let vaults = check.action === "save" ? ((await client.request({ type: "vaults" })).vaults ?? []) : [];
    vaults = [...vaults.filter((v) => v.isCurrent), ...vaults.filter((v) => !v.isCurrent)];
    return { locked: false, action: check.action, host, username: held.username, vaults };
  }

  async function write(session: BarSession, held: Held, message: Extract<BarMessage, { kind: "barSave" | "barUpdate" }>): Promise<BarResult> {
    if (message.kind === "barUpdate" && !session.itemID) return { ok: false, error: "expired" };
    if (session.busy) return { ok: false, error: "busy" };
    session.busy = true;
    const { origin } = held.frame;
    const response = await client
      .request(
        message.kind === "barSave"
          ? { type: "save", origin, username: held.username, password: held.password, vaultID: message.vaultID }
          : { type: "update", itemID: session.itemID, origin, password: held.password },
      )
      .finally(() => (session.busy = false));
    if (!response.ok) return { ok: false, error: response.error === "locked" ? "locked" : "unavailable" };
    return finish(session);
  }

  async function bar(tabId: number, message: BarMessage): Promise<BarState | BarResult> {
    const session = sessions.get(message.token, tabId);
    if (session && message.kind === "barResize") {
      await toFrame(session, { kind: "resizeSaveBar", height: Math.min(Math.max(message.height, 0), MAX_BAR_HEIGHT) }).catch(() => undefined);
      return { ok: true };
    }
    if (session && message.kind === "barClose") {
      sessions.consume(message.token, tabId);
      finish(session);
      await toFrame(session, { kind: "closeSaveBar" }).catch(() => undefined);
      return { ok: true };
    }
    // A newer capture in the tab, even from another frame, must never ride on the answer to this one.
    const held = session && pending.peek(tabId, Date.now());
    if (!session || held !== session.held) return message.kind === "barState" ? { expired: true } : { ok: false, error: "expired" };
    switch (message.kind) {
      case "barState":
        return state(session, held);
      case "barSave":
      case "barUpdate":
        return write(session, held, message);
      case "barNotNow":
        return finish(session);
      case "barNever": {
        const response = await client.request({ type: "neverSave", origin: held.frame.origin });
        if (!response.ok) return { ok: false, error: response.error === "locked" ? "locked" : "unavailable" };
        return finish(session);
      }
      case "barUnlock":
        await client.request({ type: "unlock" });
        return { ok: true };
      default:
        return { ok: false, error: "expired" };
    }
  }

  async function handle(routed: SaveRouted): Promise<unknown> {
    if (routed.from === "savebar") return bar(routed.tabId, routed.message);
    const { frame, message } = routed;
    if (message.kind === "captured") pending.hold(frame, message, Date.now());
    else if (message.kind === "typedUsername") pending.typed(frame, message.value, Date.now());
    else if (pending.shouldShow(frame, message, Date.now())) await show(frame.tabId, message.kind === "pageReady" ? frame : { frameId: 0 });
    return { ok: true };
  }

  return {
    handle,
    pending,
    dropTab(tabId: number) {
      pending.forgetTab(tabId);
      sessions.dropTab(tabId);
    },
  };
}
