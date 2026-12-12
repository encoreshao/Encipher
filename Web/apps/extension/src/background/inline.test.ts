import { describe, expect, it, vi } from "vitest";
import type { BridgeClient } from "../bridge/client";
import type { ConnectionState } from "../bridge/protocol";
import { inlineMenu, MenuSessions, recentLogin, route } from "./inline";

const id = "abcdefghijklmnop";
const base = `chrome-extension://${id}/`;
const tab = { id: 7 } as chrome.tabs.Tab;
const content = { id, tab, frameId: 3, documentId: "doc", origin: "https://accounts.example.net", url: "https://accounts.example.net/login" };
const menu = { id, tab, frameId: 4, url: `${base}menu.html#token` };
const at = (sender: chrome.runtime.MessageSender, message: unknown) => route(message, sender, id, base);

describe("route", () => {
  it("accepts openMenu from a web frame with the frame's own origin", () => {
    expect(at(content, { kind: "openMenu", fieldKind: "password", origin: "https://bank.example" })).toEqual({
      from: "content",
      frame: { tabId: 7, frameId: 3, documentId: "doc", origin: "https://accounts.example.net" },
      message: { kind: "openMenu", fieldKind: "password" },
    });
  });

  it("falls back to the frame URL when Chrome gives no origin", () => {
    const routed = at({ ...content, origin: undefined }, { kind: "openMenu", fieldKind: "otp" });
    expect(routed?.from === "content" && routed.frame.origin).toBe("https://accounts.example.net");
  });

  it("ignores content frames that are not http(s), have no tab or no frame", () => {
    const open = { kind: "openMenu", fieldKind: "username" };
    expect(at({ ...content, origin: "null", url: "data:text/html,x" }, open)).toBeNull();
    expect(at({ ...content, origin: "file://", url: "file:///x.html" }, open)).toBeNull();
    expect(at({ ...content, tab: undefined }, open)).toBeNull();
    expect(at({ ...content, frameId: undefined }, open)).toBeNull();
  });

  it("ignores another extension", () => {
    expect(at({ ...content, id: "other" }, { kind: "openMenu", fieldKind: "username" })).toBeNull();
    expect(at({ ...menu, id: "other" }, { kind: "menuItems", token: "t" })).toBeNull();
  });

  it("gives content scripts nothing but openMenu", () => {
    expect(at(content, { kind: "request", request: { type: "reveal", itemID: "x", origin: "https://bank.example" } })).toBeNull();
    expect(at(content, { kind: "menuItems", token: "t" })).toBeNull();
    expect(at(content, { kind: "menuPick", token: "t", itemID: "x" })).toBeNull();
    expect(at(content, { kind: "menuSuggest", token: "t" })).toBeNull();
    expect(at(content, { kind: "openMenu", fieldKind: "creditCard" })).toBeNull();
  });

  it("treats a page that serves its own menu.html as content", () => {
    const fake = { ...content, url: "https://evil.example/menu.html#t", origin: "https://evil.example" };
    expect(at(fake, { kind: "menuPick", token: "t", itemID: "x" })).toBeNull();
  });

  it("accepts menu messages only from the extension's menu page in a tab", () => {
    expect(at(menu, { kind: "menuPick", token: "t", itemID: "x" })).toEqual({ from: "menu", tabId: 7, message: { kind: "menuPick", token: "t", itemID: "x" } });
    expect(at({ ...menu, tab: undefined }, { kind: "menuItems", token: "t" })).toBeNull();
    expect(at({ ...menu, url: `${base}popup.html` }, { kind: "menuItems", token: "t" })).toEqual({ from: "page" });
    expect(at(menu, { kind: "menuPick", token: "t" })).toBeNull();
    expect(at(menu, { kind: "menuSuggest", token: "t" })).toEqual({ from: "menu", tabId: 7, message: { kind: "menuSuggest", token: "t" } });
    expect(at({ ...menu, url: `${base}savebar.html#t` }, { kind: "menuSuggest", token: "t" })).toBeNull();
    expect(at(menu, { kind: "menuItems", token: 5 })).toBeNull();
    expect(at(menu, { kind: "request", request: { type: "status" } })).toBeNull();
  });

  it("keeps popup and welcome messages working", () => {
    expect(at({ id, url: `${base}popup.html` }, { kind: "state" })).toEqual({ from: "page" });
    expect(at({ id, tab, frameId: 0, url: `${base}welcome.html`, origin: base.slice(0, -1) }, { kind: "pair" })).toEqual({ from: "page" });
  });
});

describe("MenuSessions", () => {
  const frame = { tabId: 7, frameId: 3, documentId: "doc", origin: "https://example.com" };
  const clock = () => {
    let now = 1_000;
    return { now: () => now, advance: (ms: number) => (now += ms) };
  };

  it("finds a session by token in the tab that opened it", () => {
    const sessions = new MenuSessions();
    const token = sessions.create(frame, "password");
    expect(token).toMatch(/^[0-9a-f-]{36}$/);
    expect(sessions.get(token, 7)).toMatchObject({ ...frame, fieldKind: "password" });
  });

  it("rejects unknown tokens and tokens from another tab", () => {
    const sessions = new MenuSessions();
    const token = sessions.create(frame, "password");
    expect(sessions.get("guess", 7)).toBeUndefined();
    expect(sessions.get(token, 8)).toBeUndefined();
    expect(sessions.get(token, 7)).toBeDefined();
  });

  it("expires sessions after two minutes", () => {
    const time = clock();
    const sessions = new MenuSessions(time.now);
    const token = sessions.create(frame, "username");
    time.advance(119_999);
    expect(sessions.get(token, 7)).toBeDefined();
    time.advance(2);
    expect(sessions.get(token, 7)).toBeUndefined();
  });

  it("is used up by a fill", () => {
    const sessions = new MenuSessions();
    const token = sessions.create(frame, "password");
    expect(sessions.consume(token, 7)).toBeDefined();
    expect(sessions.get(token, 7)).toBeUndefined();
  });

  it("keeps one menu per tab and forgets closed tabs", () => {
    const sessions = new MenuSessions();
    const first = sessions.create(frame, "password");
    const second = sessions.create({ ...frame, frameId: 0 }, "username");
    expect(sessions.get(first, 7)).toBeUndefined();
    expect(sessions.get(second, 7)).toBeDefined();
    sessions.dropTab(7);
    expect(sessions.get(second, 7)).toBeUndefined();
  });
});

describe("recentLogin", () => {
  const last = { itemID: "item", origin: "https://example.com", at: 0 };
  it("offers the login filled on this origin in the last five minutes", () => {
    expect(recentLogin(last, "https://example.com", 299_999)).toBe("item");
    expect(recentLogin(last, "https://example.com", 300_001)).toBeUndefined();
    expect(recentLogin(last, "https://other.example", 1)).toBeUndefined();
    expect(recentLogin(undefined, "https://example.com", 1)).toBeUndefined();
  });
});

describe("opening the inline menu", () => {
  const frame = { tabId: 7, frameId: 3, documentId: "doc", origin: "https://example.com" };
  const open = (states: ConnectionState[]) => {
    const state = vi.fn(async () => states.shift() ?? { kind: "ready" });
    const request = vi.fn(async () => ({ id: 1, ok: true, items: [] }));
    const inline = inlineMenu({ state, request } as unknown as BridgeClient, async () => undefined);
    const items = (token: string) => inline.handle({ from: "menu", tabId: 7, message: { kind: "menuItems", token } });
    return { state, request, items, reply: inline.handle({ from: "content", frame, message: { kind: "openMenu", fieldKind: "password" } }) as Promise<{ token: string }> };
  };

  it("opens for an unpaired browser without contacting the app and offers set-up", async () => {
    const { state, request, items, reply } = open([{ kind: "unpaired" }]);
    const { token } = await reply;
    expect(token).toMatch(/^[0-9a-f-]{36}$/);
    expect(state).not.toHaveBeenCalled();
    expect(await items(token)).toEqual({ state: "notPaired" });
    expect(request).not.toHaveBeenCalled();
  });

  it("does not swallow the first click after an outage", async () => {
    const { items, reply } = open([{ kind: "appUnavailable" }]);
    const { token } = await reply;
    expect(await items(token)).toEqual({ state: "unavailable" });
    expect(await items(token)).toMatchObject({ state: "ready" });
  });
});
