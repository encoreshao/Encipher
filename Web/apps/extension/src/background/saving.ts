import type { BridgeClient } from "../bridge/client";
import type { BarMessage, BarResult, BarState, SaveContentMessage } from "../messages";
import { type Frame, TabSessions, toFrame } from "./inline";

const HOLD_MS = 120_000;

export interface Held {
  frame: Frame;
  username: string;
  password: string;
  at: number;
}

/** Captured values live only here, in memory, until answered, the tab closes or two minutes pass. */
export class PendingSaves {
  private held = new Map<number, Held>();

  hold(frame: Frame, creds: { username: string; password: string }, now: number): void {
    this.held.set(frame.tabId, { frame, username: creds.username, password: creds.password, at: now });
  }

  peek(tabId: number, now: number): Held | undefined {
    const held = this.held.get(tabId);
    if (held && now - held.at > HOLD_MS) this.held.delete(tabId);
    return this.held.get(tabId);
  }

  take(tabId: number, now: number): Held | undefined {
    const held = this.peek(tabId, now);
    this.held.delete(tabId);
    return held;
  }

  drop(tabId: number): void {
    this.held.delete(tabId);
  }

  shouldShow(from: Frame, event: "pageReady" | "loginGone", now: number): boolean {
    const held = this.peek(from.tabId, now);
    if (!held) return false;
    if (event === "pageReady") return from.frameId === 0 && from.documentId !== held.frame.documentId;
    return from.frameId === held.frame.frameId && from.documentId === held.frame.documentId;
  }
}

interface BarSession {
  tabId: number;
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
    if ((await client.state()).kind !== "ready") return pending.drop(tabId);
    const check = await saveCheck(held);
    const offer = check.ok ? check.action === "save" || check.action === "update" : check.error === "locked";
    if (!offer) return pending.drop(tabId);
    const token = sessions.open({ tabId, itemID: check.itemID });
    await toFrame({ tabId, ...top }, { kind: "showSaveBar", token }).catch(() => undefined);
  }

  function finish(token: string, session: BarSession): BarResult {
    pending.drop(session.tabId);
    sessions.consume(token, session.tabId);
    return { ok: true };
  }

  async function state(token: string, session: BarSession, held: Held): Promise<BarState> {
    const check = await saveCheck(held);
    const host = hostOf(held.frame.origin);
    if (!check.ok && check.error === "locked") return { locked: true, action: "save", host, username: held.username, vaults: [] };
    if (!check.ok || (check.action !== "save" && check.action !== "update")) {
      finish(token, session);
      return { expired: true };
    }
    session.itemID = check.itemID;
    let vaults = check.action === "save" ? ((await client.request({ type: "vaults" })).vaults ?? []) : [];
    vaults = [...vaults.filter((v) => v.isCurrent), ...vaults.filter((v) => !v.isCurrent)];
    return { locked: false, action: check.action, host, username: held.username, vaults };
  }

  async function write(token: string, session: BarSession, held: Held, message: Extract<BarMessage, { kind: "barSave" | "barUpdate" }>): Promise<BarResult> {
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
    return finish(token, session);
  }

  async function bar(tabId: number, message: BarMessage): Promise<BarState | BarResult> {
    const session = sessions.get(message.token, tabId);
    const held = session && pending.peek(tabId, Date.now());
    if (!session || !held) return message.kind === "barState" ? { expired: true } : { ok: false, error: "expired" };
    switch (message.kind) {
      case "barState":
        return state(message.token, session, held);
      case "barSave":
      case "barUpdate":
        return write(message.token, session, held, message);
      case "barNotNow":
        return finish(message.token, session);
      case "barNever":
        await client.request({ type: "neverSave", origin: held.frame.origin });
        return finish(message.token, session);
      case "barUnlock":
        await client.request({ type: "unlock" });
        return { ok: true };
    }
  }

  async function handle(routed: SaveRouted): Promise<unknown> {
    if (routed.from === "savebar") return bar(routed.tabId, routed.message);
    const { frame, message } = routed;
    if (message.kind === "captured") pending.hold(frame, message, Date.now());
    else if (pending.shouldShow(frame, message.kind, Date.now())) await show(frame.tabId, message.kind === "pageReady" ? frame : { frameId: 0 });
    return { ok: true };
  }

  return {
    handle,
    pending,
    dropTab(tabId: number) {
      pending.drop(tabId);
      sessions.dropTab(tabId);
    },
  };
}
