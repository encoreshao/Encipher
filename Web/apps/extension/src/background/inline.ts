import type { BridgeClient } from "../bridge/client";
import type { BridgeItem, ConnectionState, Field } from "../bridge/protocol";
import type { FieldKind } from "../content/detect";
import type { ContentMessage, MenuMessage, MenuState, PickResult, ToContent } from "../messages";

const SESSION_MS = 120_000;
const RECENT_MS = 300_000;
const MAX_MENU_HEIGHT = 320;
const FIELD_KINDS = new Set<unknown>(["username", "password", "newPassword", "otp"]);
const MENU_KINDS = new Set<unknown>(["menuItems", "menuPick", "menuUnlock", "menuClose", "menuResize", "menuSetUp"]);

export interface Frame {
  tabId: number;
  frameId: number;
  documentId?: string;
  origin: string;
}

export type Routed =
  | { from: "page" }
  | { from: "content"; frame: Frame; message: ContentMessage }
  | { from: "menu"; tabId: number; message: MenuMessage };

function webOrigin(sender: chrome.runtime.MessageSender): string | null {
  let origin = sender.origin;
  if (origin === undefined) {
    try {
      origin = new URL(sender.url ?? "").origin;
    } catch {
      return null;
    }
  }
  return /^https?:\/\/[^/]+$/.test(origin) ? origin : null;
}

/** Trust comes only from Chrome's sender, never from the payload; anything unexpected is dropped. */
export function route(message: unknown, sender: chrome.runtime.MessageSender, extensionId: string, extensionBase: string): Routed | null {
  if (sender.id !== extensionId || typeof message !== "object" || message === null) return null;
  const m = message as Record<string, unknown>;
  const url = sender.url ?? "";
  if (url.startsWith(extensionBase)) {
    if (!url.startsWith(`${extensionBase}menu.html`)) return { from: "page" };
    const tabId = sender.tab?.id;
    if (tabId === undefined || !MENU_KINDS.has(m.kind) || typeof m.token !== "string") return null;
    if (m.kind === "menuPick" && typeof m.itemID !== "string") return null;
    if (m.kind === "menuResize" && !Number.isFinite(m.height)) return null;
    return { from: "menu", tabId, message: m as MenuMessage };
  }
  const tabId = sender.tab?.id;
  const frameId = sender.frameId;
  const origin = webOrigin(sender);
  if (tabId === undefined || frameId === undefined || !origin) return null;
  if (m.kind !== "openMenu" || !FIELD_KINDS.has(m.fieldKind)) return null;
  return { from: "content", frame: { tabId, frameId, documentId: sender.documentId, origin }, message: { kind: "openMenu", fieldKind: m.fieldKind as FieldKind } };
}

export interface Session extends Frame {
  fieldKind: FieldKind;
  created: number;
  items?: BridgeItem[];
  picking?: boolean;
}

export class MenuSessions {
  private sessions = new Map<string, Session>();

  constructor(private now: () => number = Date.now) {}

  create(frame: Frame, fieldKind: FieldKind): string {
    this.dropTab(frame.tabId);
    const token = crypto.randomUUID();
    this.sessions.set(token, { ...frame, fieldKind, created: this.now() });
    return token;
  }

  get(token: string, tabId: number): Session | undefined {
    const session = this.sessions.get(token);
    if (!session) return undefined;
    if (this.now() - session.created > SESSION_MS) {
      this.sessions.delete(token);
      return undefined;
    }
    return session.tabId === tabId ? session : undefined;
  }

  consume(token: string, tabId: number): Session | undefined {
    const session = this.get(token, tabId);
    if (session) this.sessions.delete(token);
    return session;
  }

  dropTab(tabId: number): void {
    for (const [token, session] of this.sessions) if (session.tabId === tabId) this.sessions.delete(token);
  }
}

export interface LastFilled {
  itemID: string;
  origin: string;
  at: number;
}

export function recentLogin(last: LastFilled | undefined, origin: string, now: number): string | undefined {
  return last && last.origin === origin && now - last.at < RECENT_MS ? last.itemID : undefined;
}

const hint = (state: ConnectionState) => (state.kind === "appUnavailable" || state.kind === "versionMismatch" ? "unavailable" : "notPaired");

export function inlineMenu(client: BridgeClient, openWelcome: () => Promise<void>) {
  const sessions = new MenuSessions();
  const lastFilled = new Map<number, LastFilled>();

  const toFrame = (frame: Frame, message: ToContent) =>
    chrome.tabs.sendMessage(frame.tabId, message, frame.documentId ? { documentId: frame.documentId } : { frameId: frame.frameId });

  async function items(session: Session): Promise<MenuState> {
    const state = await client.state();
    if (state.kind !== "ready") return { state: hint(state) };
    const response = await client.request({ type: "suggestions", origin: session.origin });
    if (!response.ok) {
      if (response.error === "locked") return { state: "locked" };
      const after = await client.state();
      return { state: after.kind === "ready" ? "unavailable" : hint(after) };
    }
    let list = response.items ?? [];
    let recent: string | undefined;
    if (session.fieldKind === "otp") {
      list = list.filter((item) => item.hasTOTP);
      const index = list.findIndex((item) => item.itemID === recentLogin(lastFilled.get(session.tabId), session.origin, Date.now()));
      if (index >= 0) {
        recent = list[index].itemID;
        list = [list[index], ...list.filter((_, i) => i !== index)];
      }
    }
    session.items = list;
    return { state: "ready", host: new URL(session.origin).hostname.replace(/^www\./, ""), fieldKind: session.fieldKind, items: list, recent };
  }

  async function pick(session: Session, token: string, itemID: string): Promise<PickResult> {
    if (!session.items?.some((item) => item.itemID === itemID)) return { ok: false, error: "expired" };
    if (session.picking) return { ok: false, error: "busy" };
    const fields: Field[] = session.fieldKind === "otp" ? ["totp"] : ["username", "password"];
    session.picking = true;
    const response = await client.request({ type: "reveal", itemID, origin: session.origin, fields }).finally(() => (session.picking = false));
    if (!response.ok) return { ok: false, error: response.error === "locked" || response.error === "declined" ? response.error : "unavailable" };
    if (!sessions.consume(token, session.tabId)) return { ok: false, error: "expired" };
    await toFrame(session, { kind: "fill", values: response.values ?? {}, origin: session.origin });
    if (session.fieldKind !== "otp") recordFill(session.tabId, itemID, session.origin);
    return { ok: true };
  }

  async function close(session: Session, token: string): Promise<void> {
    sessions.consume(token, session.tabId);
    await toFrame(session, { kind: "closeMenu" }).catch(() => undefined);
  }

  function recordFill(tabId: number, itemID: string, origin: string): void {
    lastFilled.set(tabId, { itemID, origin, at: Date.now() });
  }

  async function handle(routed: Exclude<Routed, { from: "page" }>): Promise<unknown> {
    if (routed.from === "content") {
      const state = await client.state();
      return { token: state.kind === "ready" ? sessions.create(routed.frame, routed.message.fieldKind) : null };
    }
    const { message, tabId } = routed;
    const session = sessions.get(message.token, tabId);
    if (!session) return message.kind === "menuItems" ? { state: "expired" } : { ok: false, error: "expired" };
    switch (message.kind) {
      case "menuItems":
        return items(session);
      case "menuPick":
        return pick(session, message.token, message.itemID);
      case "menuUnlock":
        await client.request({ type: "unlock" });
        return { ok: true };
      case "menuClose":
        return close(session, message.token);
      case "menuResize":
        return toFrame(session, { kind: "resizeMenu", height: Math.min(Math.max(message.height, 0), MAX_MENU_HEIGHT) });
      case "menuSetUp":
        await openWelcome();
        return close(session, message.token);
    }
  }

  return {
    handle,
    recordFill,
    dropTab(tabId: number) {
      sessions.dropTab(tabId);
      lastFilled.delete(tabId);
    },
  };
}
