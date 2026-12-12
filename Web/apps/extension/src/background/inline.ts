import type { BridgeClient } from "../bridge/client";
import type { BridgeItem, ConnectionState, Field } from "../bridge/protocol";
import type { FieldKind } from "../content/detect";
import type { BarMessage, ContentMessage, MenuMessage, MenuState, PickResult, ToContent } from "../messages";

const SESSION_MS = 120_000;
const RECENT_MS = 300_000;
const MAX_MENU_HEIGHT = 320;
const MAX_USERNAME = 1_024;
const MAX_PASSWORD = 4_096;
const FIELD_KINDS = new Set<unknown>(["username", "password", "newPassword", "otp"]);
const MENU_KINDS = new Set<unknown>(["menuItems", "menuPick", "menuSuggest", "menuUnlock", "menuClose", "menuResize", "menuSetUp"]);
const BAR_KINDS = new Set<unknown>(["barState", "barSave", "barUpdate", "barNotNow", "barNever", "barUnlock", "barResize", "barClose"]);

export interface Frame {
  tabId: number;
  frameId: number;
  documentId?: string;
  origin: string;
}

export type Routed =
  | { from: "page" }
  | { from: "content"; frame: Frame; message: ContentMessage }
  | { from: "menu"; tabId: number; message: MenuMessage }
  | { from: "savebar"; tabId: number; message: BarMessage };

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
    const tabId = sender.tab?.id;
    if (url.startsWith(`${extensionBase}savebar.html`)) {
      if (tabId === undefined || !BAR_KINDS.has(m.kind) || typeof m.token !== "string") return null;
      if (m.kind === "barSave" && m.vaultID !== undefined && typeof m.vaultID !== "string") return null;
      if (m.kind === "barResize" && !Number.isFinite(m.height)) return null;
      return { from: "savebar", tabId, message: m as BarMessage };
    }
    if (!url.startsWith(`${extensionBase}menu.html`)) return { from: "page" };
    if (tabId === undefined || !MENU_KINDS.has(m.kind) || typeof m.token !== "string") return null;
    if (m.kind === "menuPick" && typeof m.itemID !== "string") return null;
    if (m.kind === "menuResize" && !Number.isFinite(m.height)) return null;
    return { from: "menu", tabId, message: m as MenuMessage };
  }
  const tabId = sender.tab?.id;
  const frameId = sender.frameId;
  const origin = webOrigin(sender);
  if (tabId === undefined || frameId === undefined || !origin) return null;
  const frame = { tabId, frameId, documentId: sender.documentId, origin };
  switch (m.kind) {
    case "openMenu":
      return FIELD_KINDS.has(m.fieldKind) ? { from: "content", frame, message: { kind: "openMenu", fieldKind: m.fieldKind as FieldKind } } : null;
    case "captured":
      if (typeof m.username !== "string" || typeof m.password !== "string" || !m.password) return null;
      if (m.username.length > MAX_USERNAME || m.password.length > MAX_PASSWORD) return null;
      return { from: "content", frame, message: { kind: "captured", username: m.username, password: m.password } };
    case "typedUsername":
      return typeof m.value === "string" && m.value && m.value.length <= MAX_USERNAME ? { from: "content", frame, message: { kind: "typedUsername", value: m.value } } : null;
    case "pageReady":
      return frameId === 0 && typeof m.showsPassword === "boolean" ? { from: "content", frame, message: { kind: "pageReady", showsPassword: m.showsPassword } } : null;
    case "loginGone":
      return { from: "content", frame, message: { kind: "loginGone" } };
  }
  return null;
}

export interface Session extends Frame {
  fieldKind: FieldKind;
  items?: BridgeItem[];
  picking?: boolean;
}

/** One random, tab-bound, two-minute token per tab for a page Encipher draws inside a web page. */
export class TabSessions<T extends { tabId: number }> {
  private sessions = new Map<string, T & { created: number }>();

  constructor(private now: () => number = Date.now) {}

  open(value: T): string {
    this.dropTab(value.tabId);
    const token = crypto.randomUUID();
    this.sessions.set(token, { ...value, created: this.now() });
    return token;
  }

  get(token: string, tabId: number): T | undefined {
    const session = this.sessions.get(token);
    if (!session) return undefined;
    if (this.now() - session.created > SESSION_MS) {
      this.sessions.delete(token);
      return undefined;
    }
    return session.tabId === tabId ? session : undefined;
  }

  consume(token: string, tabId: number): T | undefined {
    const session = this.get(token, tabId);
    if (session) this.sessions.delete(token);
    return session;
  }

  dropTab(tabId: number): void {
    for (const [token, session] of this.sessions) if (session.tabId === tabId) this.sessions.delete(token);
  }
}

export class MenuSessions extends TabSessions<Session> {
  create(frame: Frame, fieldKind: FieldKind): string {
    return this.open({ ...frame, fieldKind });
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

export const toFrame = (frame: Pick<Frame, "tabId" | "frameId" | "documentId">, message: ToContent) =>
  chrome.tabs.sendMessage(frame.tabId, message, frame.documentId ? { documentId: frame.documentId } : { frameId: frame.frameId });

const hint = (state: ConnectionState) => (state.kind === "appUnavailable" || state.kind === "versionMismatch" ? "unavailable" : "notPaired");

export function inlineMenu(client: BridgeClient, openWelcome: () => Promise<void>, filledUsername: (frame: Frame, username: string) => void = () => undefined) {
  const sessions = new MenuSessions();
  const lastFilled = new Map<number, LastFilled>();
  let cannotGenerate = false;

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
    const canSuggest = session.fieldKind === "newPassword" && !cannotGenerate;
    return { state: "ready", host: new URL(session.origin).hostname.replace(/^www\./, ""), fieldKind: session.fieldKind, items: list, recent, canSuggest };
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
    if (response.values?.username) filledUsername(session, response.values.username);
    return { ok: true };
  }

  async function suggest(session: Session, token: string): Promise<PickResult> {
    if (session.fieldKind !== "newPassword" || !session.items || cannotGenerate) return { ok: false, error: "expired" };
    if (session.picking) return { ok: false, error: "busy" };
    session.picking = true;
    const response = await client.request({ type: "generate", origin: session.origin }).finally(() => (session.picking = false));
    if (!response.ok || !response.password) {
      if (response.error === "unsupported") cannotGenerate = true;
      return { ok: false, error: response.error === "locked" || response.error === "unsupported" ? response.error : "unavailable" };
    }
    if (!sessions.consume(token, session.tabId)) return { ok: false, error: "expired" };
    await toFrame(session, { kind: "fill", values: { newPassword: response.password }, origin: session.origin });
    return { ok: true };
  }

  async function close(session: Session, token: string): Promise<void> {
    sessions.consume(token, session.tabId);
    await toFrame(session, { kind: "closeMenu" }).catch(() => undefined);
  }

  function recordFill(tabId: number, itemID: string, origin: string): void {
    lastFilled.set(tabId, { itemID, origin, at: Date.now() });
  }

  async function handle(routed: Extract<Routed, { from: "menu" }> | { from: "content"; frame: Frame; message: Extract<ContentMessage, { kind: "openMenu" }> }): Promise<unknown> {
    if (routed.from === "content") return { token: sessions.create(routed.frame, routed.message.fieldKind) };
    const { message, tabId } = routed;
    const session = sessions.get(message.token, tabId);
    if (!session) return message.kind === "menuItems" ? { state: "expired" } : { ok: false, error: "expired" };
    switch (message.kind) {
      case "menuItems":
        return items(session);
      case "menuPick":
        return pick(session, message.token, message.itemID);
      case "menuSuggest":
        return suggest(session, message.token);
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
